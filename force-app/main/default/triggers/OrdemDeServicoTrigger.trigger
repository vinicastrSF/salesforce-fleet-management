/**
 * Mantém o campo desnormalizado Ordem_de_Servico__c.Frota__c sempre igual à frota da viatura.
 * Toda a lógica fica em OrdemDeServicoTriggerHandler.
 */
trigger OrdemDeServicoTrigger on Ordem_de_Servico__c(before insert, before update) {
    switch on Trigger.operationType {
        when BEFORE_INSERT {
            OrdemDeServicoTriggerHandler.beforeInsert(Trigger.new);
        }
        when BEFORE_UPDATE {
            OrdemDeServicoTriggerHandler.beforeUpdate(Trigger.new, Trigger.oldMap);
        }
    }
}