@IsTest
private class OrdemDeServicoTriggerHandlerTest {
    @TestSetup
    static void setup() {
        List<Frota__c> frotas = FrotaTestDataFactory.criarFrotas(2, true);
        FrotaTestDataFactory.criarViaturas(frotas[0].Id, 20, true);
    }

    @IsTest
    static void insertEmMassaPreencheFrotaDaViatura() {
        Frota__c frota = [SELECT Id FROM Frota__c WHERE Name = 'Frota Teste 0'];
        List<Viatura__c> viaturas = [SELECT Id, Name FROM Viatura__c];

        Test.startTest();
        // 20 viaturas x 15 = 300 OS: força o trigger a processar mais de um chunk de 200.
        FrotaTestDataFactory.criarOrdens(viaturas, 15, true);
        Test.stopTest();

        List<Ordem_de_Servico__c> ordens = [SELECT Frota__c FROM Ordem_de_Servico__c];
        Assert.areEqual(300, ordens.size());
        for (Ordem_de_Servico__c ordem : ordens) {
            Assert.areEqual(frota.Id, ordem.Frota__c, 'A OS deve herdar a frota da viatura');
        }
    }

    @IsTest
    static void insertIgnoraFrotaInformadaManualmente() {
        Frota__c outraFrota = [SELECT Id FROM Frota__c WHERE Name = 'Frota Teste 1'];
        Viatura__c viatura = [SELECT Id, Name, Frota__c FROM Viatura__c LIMIT 1];
        Ordem_de_Servico__c ordem = FrotaTestDataFactory.criarOrdens(new List<Viatura__c>{ viatura }, 1, false)[0];
        ordem.Frota__c = outraFrota.Id;

        Test.startTest();
        insert ordem;
        Test.stopTest();

        Assert.areEqual(viatura.Frota__c, [SELECT Frota__c FROM Ordem_de_Servico__c WHERE Id = :ordem.Id].Frota__c);
    }

    @IsTest
    static void updateDaFrotaManualEhRevertido() {
        Frota__c outraFrota = [SELECT Id FROM Frota__c WHERE Name = 'Frota Teste 1'];
        Viatura__c viatura = [SELECT Id, Name, Frota__c FROM Viatura__c LIMIT 1];
        Ordem_de_Servico__c ordem = FrotaTestDataFactory.criarOrdens(new List<Viatura__c>{ viatura }, 1, true)[0];

        Test.startTest();
        update new Ordem_de_Servico__c(Id = ordem.Id, Frota__c = outraFrota.Id);
        Test.stopTest();

        Assert.areEqual(viatura.Frota__c, [SELECT Frota__c FROM Ordem_de_Servico__c WHERE Id = :ordem.Id].Frota__c);
    }

    @IsTest
    static void updateDeOutrosCamposMantemFrota() {
        Viatura__c viatura = [SELECT Id, Name, Frota__c FROM Viatura__c LIMIT 1];
        Ordem_de_Servico__c ordem = FrotaTestDataFactory.criarOrdens(new List<Viatura__c>{ viatura }, 1, true)[0];

        Test.startTest();
        update new Ordem_de_Servico__c(Id = ordem.Id, Status__c = 'Concluída');
        Integer queriesUsadas = Limits.getQueries();
        Test.stopTest();

        Ordem_de_Servico__c atualizada = [SELECT Frota__c, Status__c FROM Ordem_de_Servico__c WHERE Id = :ordem.Id];
        Assert.areEqual('Concluída', atualizada.Status__c);
        Assert.areEqual(viatura.Frota__c, atualizada.Frota__c);
        Assert.areEqual(0, queriesUsadas, 'Sem mudança relevante, o trigger não deve consultar a viatura');
    }
}