/**
 * Preenche Ordem_de_Servico__c.Frota__c a partir de Viatura__c.Frota__c.
 *
 * Porquê desnormalizar: o componente da página da Frota precisa de procurar ordens de serviço
 * por frota (e por status) diretamente. Filtrar por Viatura__r.Frota__c obriga a um join
 * que, com 100k+ ordens, não usa índice de forma fiável. Um lookup próprio na OS é indexado
 * automaticamente e torna a consulta seletiva.
 *
 * Porquê trigger e não Flow: a mesma regra tem de ser garantida em dois objetos
 * (OS ao inserir/editar e Viatura ao mudar de frota, com volume potencialmente grande e
 * necessidade de processamento em batch). Em Apex a lógica fica num único sítio, bulkificada,
 * versionada e coberta por testes unitários.
 *
 * "without sharing": é uma regra de integridade de dados; tem de ser aplicada sempre,
 * independentemente da visibilidade do utilizador que gravou o registo.
 */
public without sharing class OrdemDeServicoTriggerHandler {
    public static void beforeInsert(List<Ordem_de_Servico__c> novas) {
        preencherFrota(novas);
    }

    public static void beforeUpdate(List<Ordem_de_Servico__c> novas, Map<Id, Ordem_de_Servico__c> antigas) {
        // Só recalcula quando algo relevante mudou (evita queries desnecessárias em updates comuns).
        // Se alguém tentar alterar Frota__c manualmente, o valor volta a ser o da viatura.
        List<Ordem_de_Servico__c> alteradas = new List<Ordem_de_Servico__c>();
        for (Ordem_de_Servico__c ordem : novas) {
            Ordem_de_Servico__c antiga = antigas.get(ordem.Id);
            if (ordem.Frota__c != antiga.Frota__c || ordem.Viatura__c != antiga.Viatura__c) {
                alteradas.add(ordem);
            }
        }
        if (!alteradas.isEmpty()) {
            preencherFrota(alteradas);
        }
    }

    private static void preencherFrota(List<Ordem_de_Servico__c> ordens) {
        Set<Id> viaturaIds = new Set<Id>();
        for (Ordem_de_Servico__c ordem : ordens) {
            if (ordem.Viatura__c != null) {
                viaturaIds.add(ordem.Viatura__c);
            }
        }
        if (viaturaIds.isEmpty()) {
            return;
        }

        // Uma única query para todo o lote do trigger (até 200 registos por chunk).
        Map<Id, Viatura__c> viaturas = new Map<Id, Viatura__c>(
            [SELECT Id, Frota__c FROM Viatura__c WHERE Id IN :viaturaIds WITH SYSTEM_MODE]
        );

        for (Ordem_de_Servico__c ordem : ordens) {
            Viatura__c viatura = viaturas.get(ordem.Viatura__c);
            ordem.Frota__c = viatura?.Frota__c;
        }
    }
}