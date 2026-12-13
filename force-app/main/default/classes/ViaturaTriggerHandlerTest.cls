@IsTest
private class ViaturaTriggerHandlerTest {
    @TestSetup
    static void setup() {
        List<Frota__c> frotas = FrotaTestDataFactory.criarFrotas(2, true);
        List<Viatura__c> viaturas = FrotaTestDataFactory.criarViaturas(frotas[0].Id, 10, true);
        FrotaTestDataFactory.criarOrdens(viaturas, 5, true);
    }

    private static Id idFrota(String nome) {
        return [SELECT Id FROM Frota__c WHERE Name = :nome].Id;
    }

    private static List<Viatura__c> moverTodasPara(Id frotaDestino) {
        List<Viatura__c> viaturas = [SELECT Id FROM Viatura__c];
        for (Viatura__c viatura : viaturas) {
            viatura.Frota__c = frotaDestino;
        }
        return viaturas;
    }

    @IsTest
    static void mudancaDeFrotaAtualizaOrdensDeFormaSincrona() {
        Id destino = idFrota('Frota Teste 1');
        List<Viatura__c> viaturas = moverTodasPara(destino);

        Test.startTest();
        update viaturas;
        Test.stopTest();

        Assert.areEqual(50, [SELECT COUNT() FROM Ordem_de_Servico__c WHERE Frota__c = :destino]);
        Assert.areEqual(0, [SELECT COUNT() FROM AsyncApexJob WHERE JobType = 'BatchApex'], 'Volume pequeno não deve usar batch');
    }

    @IsTest
    static void volumeAcimaDoLimiteUsaBatch() {
        Id destino = idFrota('Frota Teste 1');
        List<Viatura__c> viaturas = moverTodasPara(destino);
        ViaturaTriggerHandler.limiteSincrono = 10; // 50 OS > 10: força o caminho assíncrono

        Test.startTest();
        update viaturas;
        Assert.areEqual(
            0,
            [SELECT COUNT() FROM Ordem_de_Servico__c WHERE Frota__c = :destino],
            'Antes do batch correr, as OS ainda não foram atualizadas'
        );
        Test.stopTest(); // executa o batch

        Assert.areEqual(50, [SELECT COUNT() FROM Ordem_de_Servico__c WHERE Frota__c = :destino]);
        Assert.areEqual(1, [SELECT COUNT() FROM AsyncApexJob WHERE JobType = 'BatchApex']);
    }

    @IsTest
    static void updateSemMudancaDeFrotaNaoMexeNasOrdens() {
        Id origem = idFrota('Frota Teste 0');
        List<Viatura__c> viaturas = [SELECT Id FROM Viatura__c];
        for (Viatura__c viatura : viaturas) {
            viatura.Status__c = 'Em manutenção';
        }

        Test.startTest();
        update viaturas;
        Integer dmlRows = Limits.getDmlRows();
        Test.stopTest();

        Assert.areEqual(viaturas.size(), dmlRows, 'Apenas as viaturas devem ser gravadas, nenhuma OS');
        Assert.areEqual(50, [SELECT COUNT() FROM Ordem_de_Servico__c WHERE Frota__c = :origem]);
    }

    @IsTest
    static void batchEhIdempotenteEmDadosJaAlinhados() {
        Id origem = idFrota('Frota Teste 0');
        Set<Id> viaturaIds = new Map<Id, Viatura__c>([SELECT Id FROM Viatura__c]).keySet();

        Test.startTest();
        // Dados já consistentes: o batch percorre as OS e não deve alterar nada.
        Database.executeBatch(new OrdemDeServicoFrotaSyncBatch(viaturaIds));
        Test.stopTest();

        Assert.areEqual(50, [SELECT COUNT() FROM Ordem_de_Servico__c WHERE Frota__c = :origem]);
    }
}