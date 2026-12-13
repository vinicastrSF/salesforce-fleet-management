/**
 * Quando uma viatura muda de frota, repassa a nova frota para as suas ordens de serviço.
 * Toda a lógica fica em ViaturaTriggerHandler.
 */
trigger ViaturaTrigger on Viatura__c(after update) {
    switch on Trigger.operationType {
        when AFTER_UPDATE {
            ViaturaTriggerHandler.afterUpdate(Trigger.new, Trigger.oldMap);
        }
    }
}