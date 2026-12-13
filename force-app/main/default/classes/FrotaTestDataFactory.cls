/**
 * Fábrica de dados para testes unitários (Frota -> Viatura -> Ordem de Serviço).
 */
@IsTest
public class FrotaTestDataFactory {
    public static List<Frota__c> criarFrotas(Integer quantidade, Boolean inserir) {
        List<Frota__c> frotas = new List<Frota__c>();
        for (Integer i = 0; i < quantidade; i++) {
            frotas.add(new Frota__c(Name = 'Frota Teste ' + i, Regiao__c = 'Norte', Status__c = 'Ativa'));
        }
        if (inserir) {
            insert frotas;
        }
        return frotas;
    }

    public static List<Viatura__c> criarViaturas(Id frotaId, Integer quantidade, Boolean inserir) {
        List<Viatura__c> viaturas = new List<Viatura__c>();
        for (Integer i = 0; i < quantidade; i++) {
            viaturas.add(
                new Viatura__c(
                    Name = 'AA-' + String.valueOf(i).leftPad(4, '0'),
                    Frota__c = frotaId,
                    Modelo__c = 'Modelo ' + Math.mod(i, 5),
                    Status__c = 'Ativo',
                    Data_de_Aquisicao__c = Date.today().addDays(-i)
                )
            );
        }
        if (inserir) {
            insert viaturas;
        }
        return viaturas;
    }

    public static List<Ordem_de_Servico__c> criarOrdens(List<Viatura__c> viaturas, Integer porViatura, Boolean inserir) {
        List<Ordem_de_Servico__c> ordens = new List<Ordem_de_Servico__c>();
        for (Viatura__c viatura : viaturas) {
            for (Integer i = 0; i < porViatura; i++) {
                ordens.add(
                    new Ordem_de_Servico__c(
                        Name = 'OS ' + viatura.Name + ' #' + i,
                        Viatura__c = viatura.Id,
                        Tipo_de_Servico__c = 'Preventiva',
                        Status__c = 'Aberta',
                        Data_de_Abertura__c = Date.today().addDays(-i)
                    )
                );
            }
        }
        if (inserir) {
            insert ordens;
        }
        return ordens;
    }
}