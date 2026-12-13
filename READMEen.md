# Fleet Management – Salesforce Technical Exercise

> Versão em português: [READMEpt.md](READMEpt.md)

A Lightning Web Component on the **Fleet** record page that shows the fleet's **Vehicles**. Each vehicle row is followed by its **Service Orders**, all in **one table**. The table has status filters, sorting by name and date, and infinite scrolling. It is designed for 20,000+ vehicles and 100,000+ service orders per fleet.

| Exercise | Object (API name) | Label (pt-PT UI) | Meaning |
|---|---|---|---|
| Object A | `Frota__c` | Frota | Fleet |
| Object B | `Viatura__c` | Viatura | Vehicle (record name = licence plate) |
| Object C | `Ordem_de_Servico__c` | Ordem de Serviço | Service order (maintenance job) |

The UI and the data are in European Portuguese, because that is the business context. Code comments are also in Portuguese.

---

## 1. Deploy and test

### Prerequisites
- Salesforce CLI (`sf`), and a Developer Edition or sandbox org.

### Deploy

```bash
# 1. Authenticate
sf org login web --alias fleet-org

# 2. Deploy everything in the manifest and run the Apex tests
sf project deploy start --manifest manifest/package.xml --target-org fleet-org \
  --test-level RunSpecifiedTests \
  --tests FrotaHierarquiaControllerTest --tests OrdemDeServicoTriggerHandlerTest --tests ViaturaTriggerHandlerTest

# 3. Give your user access to the app, objects and Apex controller
sf org assign permset --name Gestao_de_Frotas --target-org fleet-org

# 4. Load demo data (3 fleets, 280 vehicles, ~1,300 service orders). Re-runnable.
sf apex run --file scripts/apex/dados-demo.apex --target-org fleet-org

# 5. Open the org
sf org open --target-org fleet-org
```

Then open the **Gestão de Frotas** app, go to the **Frotas** tab and open **Frota Lisboa**, the fleet with the most data. The deploy also activates the three Lightning record pages as org defaults.

### What to try
- Scroll the table: rows load 50 at a time. The batch size can be configured in Lightning App Builder.
- Click the **Nome** or **Data** column header to sort, ascending or descending.
- Combine the two filters, for example *Status da viatura = Em manutenção* and *Status da ordem de serviço = Em execução*. On the demo data, Frota Lisboa goes from 1,082 rows to 12.

### Run the tests

```bash
# Apex: 19 tests, 99% coverage (they also run as part of the deploy in step 2)
sf apex run test --target-org fleet-org --code-coverage --result-format human --wait 10 \
  --tests FrotaHierarquiaControllerTest --tests OrdemDeServicoTriggerHandlerTest --tests ViaturaTriggerHandlerTest
```

> **Optional:** the LWC also has 10 Jest unit tests in `lwc/frotaHierarquia/__tests__`. They are not needed for the deploy. To run them locally (Node.js 18+): `npm install && npm test`.

---

## 2. What is in the package

```
force-app/main/default/
├── objects/            Frota__c, Viatura__c, Ordem_de_Servico__c (fields, list views, compact layout, page activation)
├── layouts/            One page layout per object
├── flexipages/         Frota_Record_Page (hosts the LWC), Viatura_Record_Page, Ordem_de_Servico_Record_Page, app utility bar
├── tabs/ applications/ "Gestão de Frotas" app with the three tabs
├── permissionsets/     Gestao_de_Frotas: object/field access, tabs, app, Apex controller
├── triggers/           OrdemDeServicoTrigger, ViaturaTrigger
├── classes/            FrotaHierarquiaController (+Test), trigger handlers (+Tests),
│                       OrdemDeServicoFrotaSyncBatch, FrotaTestDataFactory
└── lwc/frotaHierarquia LWC + Jest tests
manifest/package.xml    Exactly the components of this exercise, for deploy and retrieve
scripts/apex/dados-demo.apex   Demo data generator
```

The data model, layouts, tabs, app, permission set and record pages were created in Setup and then retrieved into source. Apex, the triggers and the LWC were written as code.

---

## 3. Key architecture decisions

### 3.1 Data model and relationship types

```
Frota__c (A) 1 ──< Viatura__c (B) 1 ──< Ordem_de_Servico__c (C)
     ▲              Lookup, required,          Master-Detail
     │              "don't allow deletion"     (not reparentable)
     └───────────────────────────────────────── Frota__c: Lookup on C, denormalised, filled by trigger
```

**Vehicle → Fleet is a Lookup, not a Master-Detail.** One fleet can have more than 20,000 vehicles. Master-Detail would be a poor fit at that volume:

- **Sharing and ownership.** In Master-Detail the child has no owner and its access is controlled by the parent. A sharing change on one fleet would recalculate access for 20,000+ vehicles and their 100,000+ service orders. Vehicles may also need their own owners, for example a fleet manager per region.
- **Cascade delete.** Deleting one fleet would silently delete 20,000 vehicles and 100,000 service orders. The Lookup is required and set to *Don't allow deletion*, which keeps the integrity of a Master-Detail without the cascade.
- **Moving vehicles.** A vehicle can be transferred to another fleet, which is a routine business operation, without the restrictions and sharing recalculation of reparenting a Master-Detail.
- **No roll-ups needed.** Roll-up summary fields on a parent with 20,000+ children would turn that parent into a hotspot recalculated on every child change.

**Service Order → Vehicle is a Master-Detail.**

- A service order has no meaning without its vehicle. Cascade delete and inherited sharing are exactly the intended behaviour.
- Each vehicle has only a handful of service orders (about 5 on average), so there is no data skew.
- Inherited sharing means no sharing rows to store or recalculate for the largest object.
- Reparenting is disabled: a service order cannot move to another vehicle, which keeps the maintenance history auditable.
- It enables roll-ups on the vehicle if they are ever needed, for example total maintenance cost.

### 3.2 Denormalised `Ordem_de_Servico__c.Frota__c`

The component needs to find a fleet's service orders filtered by status. Filtering through the parent (`Viatura__r.Frota__c`) means a cross-object join that the query optimiser cannot reliably drive from an index at 100,000+ rows. A Lookup field on the service order itself is **automatically indexed**, so `WHERE Frota__c = :id AND Status__c = :s` stays selective.

The field is read-only for users, through field-level security and the page layout. Two triggers keep it correct:

| Trigger | Responsibility |
|---|---|
| `OrdemDeServicoTrigger` (before insert/update) | Copies the vehicle's fleet. If someone edits `Frota__c` by hand, the vehicle's fleet is restored. |
| `ViaturaTrigger` (after update) | When a vehicle moves to another fleet, updates its service orders: in the same transaction up to 2,000 rows, otherwise in `OrdemDeServicoFrotaSyncBatch`, to stay under the 10,000-DML-rows limit. |

**Why Apex triggers and not a record-triggered Flow?**
- The same rule has to hold on **two objects**.
- One of them needs a **volume-dependent sync/async decision** (inline vs batch).
- The logic is bulkified and lives in one place.
- Apex unit tests cover it, including a 300-record bulk insert and both the inline and batch paths.

A Flow would work for the simple insert case, but it would need two flows plus an asynchronous path, without fine control over volume.

### 3.3 Apex controller (`FrotaHierarquiaController.obterPagina`)
- `with sharing` and every query in `AccessLevel.USER_MODE`: CRUD, field-level security and sharing of the running user are enforced. A test confirms that a user without the permission set gets an error and the same user with it sees the data.
- Dynamic SOQL only through `Database.queryWithBinds`. Sort fields come from a whitelist, and filter values are bind variables, so there is no SOQL injection.
- Imperative (not `cacheable`), so a refresh always shows current data.

### 3.4 LWC (`frotaHierarquia`)
- A `lightning-datatable` with `enable-infinite-loading`. Each row shows a type icon, the indented name (service orders are prefixed with ↳ under their vehicle), a **parent link** (vehicle → fleet, service order → vehicle), the date, the status and the model or service type.
- The status filter options come from the real picklists through the UI API (`getPicklistValues`), so they follow Setup changes automatically.
- Changing a filter or the sort order restarts from the first page. Responses to requests made before the change are discarded, so there is no race condition.

---

## 4. Pagination / infinite-scrolling approach

**Keyset ("seek") pagination with an opaque cursor, not `OFFSET`.**

`OFFSET` is capped at 2,000 rows and gets slower the deeper you page. Keyset pagination asks for *rows after the last one already seen*:

```sql
WHERE Frota__c = :fleet
  AND (Name > :lastName OR (Name = :lastName AND Id > :lastId))   -- Id = deterministic tie-breaker
ORDER BY Name ASC, Id ASC
LIMIT :n
```

Every page therefore costs the same, whether it is page 1 or page 2,000.

**Hierarchical paging.** Each request fills a page of *N* rows as vehicle, its service orders, next vehicle, and so on. It uses **at most 2 SOQL queries**:

1. If the previous page ended in the middle of a vehicle's service orders, continue that vehicle from the last service order sent.
2. Fetch the next vehicles after the cursor, with their service orders in a child sub-query. The sub-query `LIMIT` applies per vehicle.

The cursor is a small JSON string returned to the LWC and sent back unchanged. It holds the last vehicle (sort value + Id) and, when a page ends inside a vehicle, that vehicle plus the last service order. It also stores a signature of the fleet, filters and sort order. A cursor created under different filters is rejected.

**Sorting** by Name or Date applies at both levels: vehicles are ordered by the chosen field, and each vehicle's service orders by the same field and direction.

**Filters** combine with AND:

| Vehicle status | Service order status | Result |
|---|---|---|
| set | – | Vehicles with that status, each with all its service orders |
| – | set | Only vehicles that have service orders with that status, showing only those orders (semi-join on the indexed `Frota__c`) |
| set | set | Both conditions |

**Verified on real data.** Walking all 1,082 rows of Frota Lisboa in 22 pages, sorted by name ascending and by date descending, returned every row exactly once. The Apex tests repeat this walk with page sizes from 1 to 5 to force every edge case: page ending right after a vehicle, in the middle of its service orders, on a vehicle with no orders, and with ties on the sort field.

---

## 5. Assumptions and known limitations

- **Volume tested.** A Developer Edition has 5 MB of data storage, about 2,500 records, so the 20,000 / 100,000 volume could not be loaded. The demo uses about 1,550 records. Scalability comes from the design (indexed filters, keyset pagination, constant work per request, no `OFFSET`/`COUNT`) and is not benchmarked at full volume.
- **No total count.** `COUNT()` over 100,000+ rows would count against the 50,000-query-rows limit, so the UI shows *"N registos carregados"* and whether more rows exist.
- **Browser cap.** The server cost per page is constant but the DOM is not, so the LWC stops at 2,000 loaded rows and asks the user to refine the filters.
- **Global ordering.** Because the view is grouped by vehicle, sorting by date orders the vehicles and the service orders inside each vehicle. It is not one interleaved timeline of all service orders across the fleet.
- **Sort fields must be non-null.** Name and the two date fields are required, which keyset pagination relies on.
- **Service-order status filter at extreme volume.** The semi-join is driven by the `Frota__c` index. If one fleet held 100,000+ orders and a status matched a large share of them, a composite custom index on (`Frota__c`, `Status__c`), requested from Salesforce Support, would be the next step.
- **Parent-child skew.** The Lookup avoids the Master-Detail sharing and cascade costs, but 20,000+ children under one fleet can still cause record-lock contention on very concurrent inserts to the same fleet. Bulk loads should be grouped by fleet.
- **Eventual consistency.** When a fleet change affects more than 2,000 service orders, `Frota__c` on those orders is updated asynchronously by the batch.
- **Record types.** There are none. Filter options use the default record type.
- **UI texts** are in the component, not in Custom Labels. Moving them to Custom Labels would be the next step for translation.
- The app's utility bar keeps the API name Salesforce generated, `Gest_o_de_Frotas_UtilityBar`.
