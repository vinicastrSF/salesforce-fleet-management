/**
 * Sincroniza Ordem_de_Servico__c.Frota__c com a frota atual da viatura, em lotes.
 * Usado por ViaturaTriggerHandler quando o volume de OS a atualizar é grande demais
 * para a transação síncrona. O QueryLocator suporta até 50 milhões de registos.
 */
public without sharing class OrdemDeServicoFrotaSyncBatch implements Database.Batchable<SObject> {
    private final Set<Id> viaturaIds;

    public OrdemDeServicoFrotaSyncBatch(Set<Id> viaturaIds) {
        this.viaturaIds = viaturaIds;
    }

    public Database.QueryLocator start(Database.BatchableContext contexto) {
        return Database.getQueryLocator(
            [
                SELECT Id, Frota__c, Viatura__r.Frota__c
                FROM Ordem_de_Servico__c
                WHERE Viatura__c IN :viaturaIds
                WITH SYSTEM_MODE
            ]
        );
    }

    public void execute(Database.BatchableContext contexto, List<Ordem_de_Servico__c> ordens) {
        List<Ordem_de_Servico__c> paraAtualizar = new List<Ordem_de_Servico__c>();
        for (Ordem_de_Servico__c ordem : ordens) {
            if (ordem.Frota__c != ordem.Viatura__r.Frota__c) {
                paraAtualizar.add(new Ordem_de_Servico__c(Id = ordem.Id, Frota__c = ordem.Viatura__r.Frota__c));
            }
        }
        update paraAtualizar;
    }

    public void finish(Database.BatchableContext contexto) {
        // Sem ação: a sincronização é idempotente e pode ser reexecutada se necessário.
    }
}