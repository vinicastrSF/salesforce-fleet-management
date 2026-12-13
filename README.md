# Fleet Management – Salesforce Technical Exercise

A Lightning Web Component on the **Fleet** record page that lists the fleet's **Vehicles**, each followed by its **Service Orders**, in a single table. The table has status filters, sorting by name and date, and infinite scrolling. It is designed for 20,000+ vehicles and 100,000+ service orders per fleet.

Um Lightning Web Component na página da **Frota** que lista as **Viaturas**, cada uma seguida das suas **Ordens de Serviço**, numa única tabela. A tabela tem filtros de status, ordenação por nome e data e rolagem infinita. Foi desenhada para 20.000+ viaturas e 100.000+ ordens de serviço por frota.

## Documentation / Documentação

- 🇬🇧 **English:** [READMEen.md](READMEen.md)
- 🇵🇹 **Português:** [READMEpt.md](READMEpt.md)

Both versions cover deployment and testing, key architecture decisions, the pagination approach, and assumptions and known limitations.

As duas versões cobrem o deploy e os testes, as decisões de arquitetura, a abordagem de paginação e as premissas e limitações.

## Quick start

```bash
sf project deploy start --manifest manifest/package.xml --target-org <alias> \
  --test-level RunSpecifiedTests \
  --tests FrotaHierarquiaControllerTest --tests OrdemDeServicoTriggerHandlerTest --tests ViaturaTriggerHandlerTest
sf org assign permset --name Gestao_de_Frotas --target-org <alias>
sf apex run --file scripts/apex/dados-demo.apex --target-org <alias>
```

Then open the **Gestão de Frotas** app → **Frotas** → **Frota Lisboa**.
