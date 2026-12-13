/**
 * Quando uma viatura muda de frota, as suas ordens de serviço têm de acompanhar
 * (Ordem_de_Servico__c.Frota__c é um campo desnormalizado – ver OrdemDeServicoTriggerHandler).
 *
 * Volume: uma viatura tem tipicamente poucas OS, mas uma alteração em massa (ex.: transferir
 * centenas de viaturas de frota via Data Loader) pode envolver milhares de OS. Para não exceder
 * o limite de 10.000 linhas de DML por transação:
 *  - até LIMITE_SINCRONO ordens  -> atualiza na mesma transação (consistência imediata);
 *  - acima disso                 -> delega para OrdemDeServicoFrotaSyncBatch (assíncrono).
 */
public without sharing class ViaturaTriggerHandler {
    @TestVisible
    private static Integer limiteSincrono = 2000;

    public static void afterUpdate(List<Viatura__c> novas, Map<Id, Viatura__c> antigas) {
        Map<Id, Id> novaFrotaPorViatura = new Map<Id, Id>();
        for (Viatura__c viatura : novas) {
            if (viatura.Frota__c != antigas.get(viatura.Id).Frota__c) {
                novaFrotaPorViatura.put(viatura.Id, viatura.Frota__c);
            }
        }
        if (novaFrotaPorViatura.isEmpty()) {
            return;
        }

        Set<Id> viaturaIds = novaFrotaPorViatura.keySet();

        // Um batch não pode ser iniciado a partir de outro batch ou de um @future.
        Boolean podeUsarBatch = !System.isBatch() && !System.isFuture();
        if (podeUsarBatch) {
            // COUNT() com LIMIT: só precisamos de saber se passa do limite, não o total exato.
            Integer limiteContagem = limiteSincrono + 1;
            Integer total = [
                SELECT COUNT()
                FROM Ordem_de_Servico__c
                WHERE Viatura__c IN :viaturaIds
                WITH SYSTEM_MODE
                LIMIT :limiteContagem
            ];
            if (total > limiteSincrono) {
                Database.executeBatch(new OrdemDeServicoFrotaSyncBatch(viaturaIds));
                return;
            }
        }

        // Registos novos só com Id + Frota__c: o DML não pode levar Viatura__c, que é um
        // Master-Detail não reparentável (não atualizável).
        List<Ordem_de_Servico__c> paraAtualizar = new List<Ordem_de_Servico__c>();
        for (Ordem_de_Servico__c ordem : [
            SELECT Id, Viatura__c
            FROM Ordem_de_Servico__c
            WHERE Viatura__c IN :viaturaIds
            WITH SYSTEM_MODE
        ]) {
            paraAtualizar.add(new Ordem_de_Servico__c(Id = ordem.Id, Frota__c = novaFrotaPorViatura.get(ordem.Viatura__c)));
        }
        // Erros propagam para a gravação da viatura: ou tudo fica consistente, ou nada é gravado.
        update paraAtualizar;
    }
}