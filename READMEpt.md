# Gestão de Frotas – Exercício Técnico Salesforce

> English version: [READMEen.md](READMEen.md)

Um Lightning Web Component na página de registo da **Frota** que mostra as **Viaturas** dessa frota. Cada viatura é seguida pelas suas **Ordens de Serviço**, tudo **numa única tabela**. A tabela tem filtros de status, ordenação por nome e por data e rolagem infinita. Foi desenhada para 20.000+ viaturas e 100.000+ ordens de serviço por frota.

| Exercício | Objeto (API name) | Label (UI) | Significado |
|---|---|---|---|
| Objeto A | `Frota__c` | Frota | Frota de viaturas |
| Objeto B | `Viatura__c` | Viatura | Viatura (nome do registo = matrícula) |
| Objeto C | `Ordem_de_Servico__c` | Ordem de Serviço | Intervenção de manutenção |

A interface e os dados estão em português europeu, porque é o contexto do negócio. Os comentários do código também estão em português.

---

## 1. Deploy e testes

### Pré-requisitos
- Salesforce CLI (`sf`) e uma org Developer Edition ou sandbox.

### Deploy

```bash
# 1. Autenticar
sf org login web --alias fleet-org

# 2. Fazer deploy de tudo o que está no manifesto e correr os testes Apex
sf project deploy start --manifest manifest/package.xml --target-org fleet-org \
  --test-level RunSpecifiedTests \
  --tests FrotaHierarquiaControllerTest --tests OrdemDeServicoTriggerHandlerTest --tests ViaturaTriggerHandlerTest

# 3. Dar ao seu utilizador acesso à app, aos objetos e ao controller Apex
sf org assign permset --name Gestao_de_Frotas --target-org fleet-org

# 4. Carregar dados de demonstração (3 frotas, 280 viaturas, ~1.300 ordens de serviço). Pode ser repetido.
sf apex run --file scripts/apex/dados-demo.apex --target-org fleet-org

# 5. Abrir a org
sf org open --target-org fleet-org
```

Depois, abra a app **Gestão de Frotas**, vá ao separador **Frotas** e abra a **Frota Lisboa**, a frota com mais dados. O deploy também ativa as três Lightning Record Pages como padrão da org.

### O que experimentar
- Rolar a tabela: as linhas chegam de 50 em 50. O tamanho de cada carregamento é configurável no Lightning App Builder.
- Clicar no cabeçalho **Nome** ou **Data** para ordenar, ascendente ou descendente.
- Combinar os dois filtros, por exemplo *Status da viatura = Em manutenção* e *Status da ordem de serviço = Em execução*. Com os dados de demonstração, a Frota Lisboa passa de 1.082 linhas para 12.

### Correr os testes

```bash
# Apex: 19 testes, 99% de cobertura (também correm durante o deploy do passo 2)
sf apex run test --target-org fleet-org --code-coverage --result-format human --wait 10 \
  --tests FrotaHierarquiaControllerTest --tests OrdemDeServicoTriggerHandlerTest --tests ViaturaTriggerHandlerTest
```

> **Opcional:** o LWC tem também 10 testes unitários Jest em `lwc/frotaHierarquia/__tests__`. Não são necessários para o deploy. Para os correr localmente (Node.js 18+): `npm install && npm test`.

---

## 2. Conteúdo do pacote

```
force-app/main/default/
├── objects/            Frota__c, Viatura__c, Ordem_de_Servico__c (campos, list views, compact layout, ativação das páginas)
├── layouts/            Um page layout por objeto
├── flexipages/         Frota_Record_Page (com o LWC), Viatura_Record_Page, Ordem_de_Servico_Record_Page, utility bar da app
├── tabs/ applications/ App "Gestão de Frotas" com os três separadores
├── permissionsets/     Gestao_de_Frotas: acesso a objetos/campos, separadores, app e controller Apex
├── triggers/           OrdemDeServicoTrigger, ViaturaTrigger
├── classes/            FrotaHierarquiaController (+Test), handlers dos triggers (+Tests),
│                       OrdemDeServicoFrotaSyncBatch, FrotaTestDataFactory
└── lwc/frotaHierarquia LWC + testes Jest
manifest/package.xml    Exatamente os componentes deste exercício, para deploy e retrieve
scripts/apex/dados-demo.apex   Gerador de dados de demonstração
```

O modelo de dados, os layouts, os separadores, a app, o permission set e as record pages foram criados no Setup e depois trazidos para o código-fonte com retrieve. O Apex, os triggers e o LWC foram escritos como código.

---

## 3. Principais decisões de arquitetura

### 3.1 Modelo de dados e tipos de relação

```
Frota__c (A) 1 ──< Viatura__c (B) 1 ──< Ordem_de_Servico__c (C)
     ▲              Lookup, obrigatório,       Master-Detail
     │              "don't allow deletion"     (sem reparenting)
     └───────────────────────────────────────── Frota__c: Lookup em C, desnormalizado, preenchido por trigger
```

**Viatura → Frota é Lookup, e não Master-Detail.** Uma frota pode ter mais de 20.000 viaturas. Com esse volume, o Master-Detail não é adequado:

- **Partilha e propriedade.** No Master-Detail, o filho não tem proprietário e o acesso a ele é controlado pelo pai. Uma alteração de partilha numa frota recalcularia o acesso a 20.000+ viaturas e às suas 100.000+ ordens de serviço. Além disso, as viaturas podem precisar de proprietário próprio, por exemplo um gestor de frota por região.
- **Eliminação em cascata.** Apagar uma frota apagaria silenciosamente 20.000 viaturas e 100.000 ordens de serviço. O Lookup é obrigatório e está configurado como *Don't allow deletion*: mantém a integridade de um Master-Detail, sem a cascata.
- **Transferência de viaturas.** Uma viatura pode passar para outra frota, que é uma operação normal do negócio, sem as restrições e o recálculo de partilha de mudar o pai de um Master-Detail.
- **Não há necessidade de roll-ups.** Campos roll-up summary num pai com 20.000+ filhos tornariam esse registo um ponto de contenção, recalculado a cada alteração de um filho.

**Ordem de Serviço → Viatura é Master-Detail.**

- Uma ordem de serviço não faz sentido sem a sua viatura. A eliminação em cascata e a partilha herdada são exatamente o comportamento pretendido.
- Cada viatura tem poucas ordens de serviço (cerca de 5 em média), por isso não há concentração de dados (*data skew*).
- Com a partilha herdada, não há registos de partilha a guardar nem a recalcular para o maior objeto.
- O reparenting está desativado: uma ordem de serviço não pode passar para outra viatura, o que mantém o histórico de manutenção auditável.
- Permite roll-ups na viatura se um dia forem necessários, por exemplo o custo total de manutenção.

### 3.2 Campo desnormalizado `Ordem_de_Servico__c.Frota__c`

O componente precisa de encontrar as ordens de serviço de uma frota, filtradas por status. Filtrar através do pai (`Viatura__r.Frota__c`) implica um join entre objetos que o otimizador de queries não consegue apoiar num índice de forma fiável com 100.000+ linhas. Um Lookup na própria ordem de serviço é **indexado automaticamente**, por isso `WHERE Frota__c = :id AND Status__c = :s` continua seletivo.

O campo é só de leitura para os utilizadores, através da segurança de campo e do page layout. Dois triggers mantêm-no correto:

| Trigger | Responsabilidade |
|---|---|
| `OrdemDeServicoTrigger` (before insert/update) | Copia a frota da viatura. Se alguém editar `Frota__c` à mão, repõe a frota da viatura. |
| `ViaturaTrigger` (after update) | Quando uma viatura muda de frota, atualiza as suas ordens de serviço: na mesma transação até 2.000 linhas, caso contrário no `OrdemDeServicoFrotaSyncBatch`, para não exceder o limite de 10.000 linhas de DML. |

**Porquê triggers Apex e não um Flow de registo?**
- A mesma regra tem de valer em **dois objetos**.
- Num deles é preciso **decidir entre processamento síncrono e assíncrono consoante o volume** (na própria transação ou em batch).
- A lógica está bulkificada e concentrada num só sítio.
- Testes unitários Apex cobrem-na, incluindo uma inserção em massa de 300 registos e os dois caminhos, síncrono e batch.

Um Flow resolveria o caso simples da inserção, mas precisaria de dois flows e de um caminho assíncrono, sem controlo fino do volume.

### 3.3 Controller Apex (`FrotaHierarquiaController.obterPagina`)
- `with sharing` e todas as queries em `AccessLevel.USER_MODE`: aplicam-se as permissões de objeto, a segurança de campo e a partilha do utilizador. Um teste confirma que um utilizador sem o permission set recebe um erro e que o mesmo utilizador, com ele, vê os dados.
- SOQL dinâmico apenas através de `Database.queryWithBinds`. Os campos de ordenação vêm de uma lista fixa e os valores dos filtros são bind variables, por isso não há SOQL injection.
- Imperativo (não `cacheable`), para que atualizar a lista mostre sempre os dados atuais.

### 3.4 LWC (`frotaHierarquia`)
- Um `lightning-datatable` com `enable-infinite-loading`. Cada linha mostra um ícone do tipo, o nome com indentação (as ordens de serviço aparecem com ↳ por baixo da sua viatura), uma **ligação ao registo pai** (viatura → frota, ordem de serviço → viatura), a data, o status e o modelo ou tipo de serviço.
- As opções dos filtros de status vêm das picklists reais, através da UI API (`getPicklistValues`), e acompanham automaticamente as alterações feitas no Setup.
- Mudar um filtro ou a ordenação recomeça da primeira página. As respostas a pedidos feitos antes da mudança são descartadas, por isso não há condições de corrida.

---

## 4. Abordagem de paginação / rolagem infinita

**Paginação por keyset ("seek") com um cursor opaco, e não `OFFSET`.**

O `OFFSET` está limitado a 2.000 linhas e fica mais lento quanto mais fundo se vai. A paginação por keyset pede *as linhas a seguir à última já vista*:

```sql
WHERE Frota__c = :frota
  AND (Name > :ultimoNome OR (Name = :ultimoNome AND Id > :ultimoId))   -- Id = desempate determinístico
ORDER BY Name ASC, Id ASC
LIMIT :n
```

Assim, cada página custa o mesmo, seja a página 1 ou a página 2.000.

**Paginação hierárquica.** Cada pedido preenche uma página de *N* linhas na ordem viatura, as suas ordens de serviço, próxima viatura, e assim por diante. Usa **no máximo 2 queries SOQL**:

1. Se a página anterior terminou a meio das ordens de serviço de uma viatura, continua essa viatura a partir da última ordem enviada.
2. Obtém as próximas viaturas depois do cursor, já com as suas ordens de serviço numa subquery. O `LIMIT` da subquery aplica-se a cada viatura.

O cursor é um pequeno texto JSON que o LWC recebe e devolve sem alterar. Guarda a última viatura (valor de ordenação + Id) e, quando a página termina a meio de uma viatura, essa viatura e a última ordem de serviço. Guarda também uma assinatura da frota, dos filtros e da ordenação. Um cursor criado com outros filtros é rejeitado.

**Ordenação** por Nome ou Data aplica-se aos dois níveis: as viaturas são ordenadas pelo campo escolhido, e as ordens de serviço de cada viatura pelo mesmo campo e na mesma direção.

**Filtros** combinam-se com E:

| Status da viatura | Status da ordem de serviço | Resultado |
|---|---|---|
| definido | – | Viaturas com esse status, cada uma com todas as suas ordens de serviço |
| – | definido | Só as viaturas que têm ordens de serviço com esse status, e só essas ordens (semi-join pelo `Frota__c` indexado) |
| definido | definido | As duas condições |

**Verificado com dados reais.** Percorrer as 1.082 linhas da Frota Lisboa em 22 páginas, por nome ascendente e por data descendente, devolveu cada linha exatamente uma vez. Os testes Apex repetem este percurso com páginas de 1 a 5 linhas para forçar todos os casos-limite: página a terminar logo a seguir a uma viatura, a meio das suas ordens, numa viatura sem ordens e com empates no campo de ordenação.

---

## 5. Premissas e limitações conhecidas

- **Volume testado.** Uma Developer Edition tem 5 MB de armazenamento de dados, cerca de 2.500 registos, por isso não foi possível carregar o volume de 20.000 / 100.000. A demonstração usa cerca de 1.550 registos. A escalabilidade vem do desenho (filtros indexados, paginação por keyset, trabalho constante por pedido, sem `OFFSET`/`COUNT`) e não foi medida com o volume total.
- **Sem contagem total.** Um `COUNT()` sobre 100.000+ linhas contaria para o limite de 50.000 linhas consultadas, por isso a interface mostra *"N registos carregados"* e se ainda há mais linhas.
- **Limite no browser.** O custo por página no servidor é constante, mas o DOM não. O LWC para aos 2.000 registos carregados e pede ao utilizador que refine os filtros.
- **Ordenação global.** Como a vista está agrupada por viatura, ordenar por data ordena as viaturas e as ordens de serviço dentro de cada viatura. Não é uma cronologia única de todas as ordens da frota.
- **Os campos de ordenação não podem ser nulos.** O Nome e os dois campos de data são obrigatórios, e a paginação por keyset depende disso.
- **Filtro por status da ordem de serviço com volume extremo.** O semi-join apoia-se no índice de `Frota__c`. Se uma frota tivesse 100.000+ ordens e um status correspondesse a grande parte delas, o passo seguinte seria um índice personalizado composto em (`Frota__c`, `Status__c`), pedido ao Suporte Salesforce.
- **Concentração de filhos num pai.** O Lookup evita os custos de partilha e de cascata do Master-Detail, mas 20.000+ filhos numa única frota ainda podem causar contenção de bloqueio de registos com inserções muito concorrentes na mesma frota. As cargas em massa devem ser agrupadas por frota.
- **Consistência eventual.** Quando uma mudança de frota afeta mais de 2.000 ordens de serviço, o `Frota__c` dessas ordens é atualizado de forma assíncrona pelo batch.
- **Record types.** Não existem. As opções dos filtros usam o record type por omissão.
- **Os textos da interface** estão no componente e não em Custom Labels. Passá-los para Custom Labels seria o passo seguinte para tradução.
- A utility bar da app mantém o nome de API gerado pelo Salesforce, `Gest_o_de_Frotas_UtilityBar`.
