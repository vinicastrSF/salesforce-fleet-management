@IsTest
private class FrotaHierarquiaControllerTest {
    /*
     * Massa de dados (Frota Teste 0):
     *   AA-0000  hoje     Ativo          -> OS #0, #1 (Concluída), #2
     *   AA-0001  hoje-1   Em manutenção  -> (sem OS)
     *   AA-0002  hoje-2   Ativo          -> OS #0..#4 (#3 Concluída)
     * Frota Teste 1 (não pode aparecer): BB-0000 com 2 OS.
     * Total esperado na Frota Teste 0: 3 viaturas + 8 OS = 11 linhas.
     */
    @TestSetup
    static void setup() {
        List<Frota__c> frotas = FrotaTestDataFactory.criarFrotas(2, true);

        List<Viatura__c> viaturas = FrotaTestDataFactory.criarViaturas(frotas[0].Id, 3, false);
        viaturas[1].Status__c = 'Em manutenção';
        insert viaturas;

        List<Ordem_de_Servico__c> ordens = new List<Ordem_de_Servico__c>();
        ordens.addAll(FrotaTestDataFactory.criarOrdens(new List<Viatura__c>{ viaturas[0] }, 3, false));
        ordens.addAll(FrotaTestDataFactory.criarOrdens(new List<Viatura__c>{ viaturas[2] }, 5, false));
        ordens[1].Status__c = 'Concluída'; // OS AA-0000 #1
        ordens[6].Status__c = 'Concluída'; // OS AA-0002 #3
        insert ordens;

        Viatura__c outra = FrotaTestDataFactory.criarViaturas(frotas[1].Id, 1, false)[0];
        outra.Name = 'BB-0000';
        insert outra;
        FrotaTestDataFactory.criarOrdens(new List<Viatura__c>{ outra }, 2, true);
    }

    // ------------------------------------------------------------------ helpers

    private static Id frotaId() {
        return [SELECT Id FROM Frota__c WHERE Name = 'Frota Teste 0'].Id;
    }

    /** Percorre todas as páginas como o LWC faria (rolagem infinita) e devolve todas as linhas. */
    private static List<FrotaHierarquiaController.Linha> percorrer(
        String statusViatura,
        String statusOs,
        String ordenarPor,
        String direcao,
        Integer tamanho
    ) {
        List<FrotaHierarquiaController.Linha> todas = new List<FrotaHierarquiaController.Linha>();
        String cursor = null;
        for (Integer chamadas = 0; chamadas < 30; chamadas++) {
            FrotaHierarquiaController.Pagina pagina = FrotaHierarquiaController.obterPagina(
                frotaId(),
                statusViatura,
                statusOs,
                ordenarPor,
                direcao,
                cursor,
                tamanho
            );
            Assert.isTrue(pagina.linhas.size() <= tamanho, 'Página nunca excede o tamanho pedido');
            todas.addAll(pagina.linhas);
            cursor = pagina.cursor;
            if (!pagina.temMais) {
                return todas;
            }
        }
        Assert.fail('A paginação não terminou');
        return null;
    }

    private static List<String> nomes(List<FrotaHierarquiaController.Linha> linhas) {
        List<String> resultado = new List<String>();
        for (FrotaHierarquiaController.Linha linha : linhas) {
            resultado.add(linha.nome);
        }
        return resultado;
    }

    private static final List<String> ORDEM_POR_NOME_ASC = new List<String>{
        'AA-0000',
        'OS AA-0000 #0',
        'OS AA-0000 #1',
        'OS AA-0000 #2',
        'AA-0001',
        'AA-0002',
        'OS AA-0002 #0',
        'OS AA-0002 #1',
        'OS AA-0002 #2',
        'OS AA-0002 #3',
        'OS AA-0002 #4'
    };

    // ------------------------------------------------------------------ hierarquia e conteúdo

    @IsTest
    static void primeiraPaginaTrazViaturasSeguidasDasSuasOrdens() {
        Test.startTest();
        FrotaHierarquiaController.Pagina pagina = FrotaHierarquiaController.obterPagina(
            frotaId(),
            null,
            null,
            'nome',
            'asc',
            null,
            50
        );
        Test.stopTest();

        Assert.areEqual(ORDEM_POR_NOME_ASC, nomes(pagina.linhas), 'Outra frota não pode aparecer');
        Assert.isFalse(pagina.temMais);

        FrotaHierarquiaController.Linha viatura = pagina.linhas[0];
        Assert.areEqual(FrotaHierarquiaController.TIPO_VIATURA, viatura.tipo);
        Assert.areEqual(0, viatura.nivel);
        Assert.areEqual('Frota Teste 0', viatura.paiNome, 'O pai da viatura é a frota');
        Assert.areEqual(frotaId(), viatura.paiId);

        FrotaHierarquiaController.Linha ordem = pagina.linhas[1];
        Assert.areEqual(FrotaHierarquiaController.TIPO_OS, ordem.tipo);
        Assert.areEqual(1, ordem.nivel);
        Assert.areEqual('AA-0000', ordem.paiNome, 'O pai da OS é a viatura');
        Assert.areEqual(viatura.id, ordem.paiId);
        Assert.areEqual('Preventiva', ordem.detalhe);
    }

    // ------------------------------------------------------------------ paginação (keyset)

    @IsTest
    static void paginacaoNaoPerdeNemDuplicaLinhasEmQualquerTamanho() {
        Test.startTest();
        // Tamanhos pequenos forçam todos os cortes: a meio das OS, logo após a viatura, viatura sem OS...
        for (Integer tamanho = 1; tamanho <= 5; tamanho++) {
            Assert.areEqual(
                ORDEM_POR_NOME_ASC,
                nomes(percorrer(null, null, 'nome', 'asc', tamanho)),
                'Sequência diferente com página de ' + tamanho
            );
        }
        Test.stopTest();
    }

    @IsTest
    static void ordenacaoPorDataAscendentePaginada() {
        // Viaturas: AA-0002 (hoje-2), AA-0001 (hoje-1), AA-0000 (hoje); OS: data mais antiga primeiro.
        List<String> esperado = new List<String>{
            'AA-0002',
            'OS AA-0002 #4',
            'OS AA-0002 #3',
            'OS AA-0002 #2',
            'OS AA-0002 #1',
            'OS AA-0002 #0',
            'AA-0001',
            'AA-0000',
            'OS AA-0000 #2',
            'OS AA-0000 #1',
            'OS AA-0000 #0'
        };

        Test.startTest();
        List<String> numaPagina = nomes(percorrer(null, null, 'data', 'asc', 50));
        List<String> paginado = nomes(percorrer(null, null, 'data', 'asc', 2));
        Test.stopTest();

        Assert.areEqual(esperado, numaPagina);
        Assert.areEqual(esperado, paginado);
    }

    @IsTest
    static void ordenacaoPorNomeDescendente() {
        List<String> esperado = new List<String>{
            'AA-0002',
            'OS AA-0002 #4',
            'OS AA-0002 #3',
            'OS AA-0002 #2',
            'OS AA-0002 #1',
            'OS AA-0002 #0',
            'AA-0001',
            'AA-0000',
            'OS AA-0000 #2',
            'OS AA-0000 #1',
            'OS AA-0000 #0'
        };

        Test.startTest();
        List<String> paginado = nomes(percorrer(null, null, 'nome', 'desc', 3));
        Test.stopTest();

        Assert.areEqual(esperado, paginado);
    }

    @IsTest
    static void empatesNaDataSaoDesempatadosPeloId() {
        // Todas as viaturas e OS com a mesma data: só o Id distingue a ordem.
        List<Viatura__c> viaturas = [SELECT Id FROM Viatura__c];
        for (Viatura__c viatura : viaturas) {
            viatura.Data_de_Aquisicao__c = Date.today();
        }
        update viaturas;
        List<Ordem_de_Servico__c> ordens = [SELECT Id FROM Ordem_de_Servico__c];
        for (Ordem_de_Servico__c ordem : ordens) {
            ordem.Data_de_Abertura__c = Date.today();
        }
        update ordens;

        Test.startTest();
        List<FrotaHierarquiaController.Linha> numaPagina = percorrer(null, null, 'data', 'desc', 50);
        List<FrotaHierarquiaController.Linha> paginado = percorrer(null, null, 'data', 'desc', 1);
        Test.stopTest();

        Assert.areEqual(11, paginado.size());
        Set<Id> ids = new Set<Id>();
        for (Integer i = 0; i < paginado.size(); i++) {
            Assert.areEqual(numaPagina[i].id, paginado[i].id, 'Ordem estável na posição ' + i);
            ids.add(paginado[i].id);
        }
        Assert.areEqual(11, ids.size(), 'Sem duplicados');
    }

    // ------------------------------------------------------------------ filtros

    @IsTest
    static void filtroPorStatusDeViatura() {
        Test.startTest();
        List<String> emManutencao = nomes(percorrer('Em manutenção', null, 'nome', 'asc', 50));
        List<String> ativas = nomes(percorrer('Ativo', null, 'nome', 'asc', 2));
        Test.stopTest();

        Assert.areEqual(new List<String>{ 'AA-0001' }, emManutencao);
        Assert.areEqual(10, ativas.size(), 'Viaturas ativas com todas as suas OS');
        Assert.isFalse(ativas.contains('AA-0001'));
    }

    @IsTest
    static void filtroPorStatusDeOrdemMostraSoViaturasComOrdensCorrespondentes() {
        List<String> esperado = new List<String>{ 'AA-0000', 'OS AA-0000 #1', 'AA-0002', 'OS AA-0002 #3' };

        Test.startTest();
        List<String> numaPagina = nomes(percorrer(null, 'Concluída', 'nome', 'asc', 50));
        List<String> paginado = nomes(percorrer(null, 'Concluída', 'nome', 'asc', 1));
        Test.stopTest();

        Assert.areEqual(esperado, numaPagina);
        Assert.areEqual(esperado, paginado);
    }

    @IsTest
    static void filtrosDeViaturaEOrdemCombinam() {
        // Viaturas "Ativo" (AA-0000, AA-0002) com OS "Aberta" (todas menos #1 de AA-0000 e #3 de AA-0002).
        List<String> esperado = new List<String>{
            'AA-0000',
            'OS AA-0000 #0',
            'OS AA-0000 #2',
            'AA-0002',
            'OS AA-0002 #0',
            'OS AA-0002 #1',
            'OS AA-0002 #2',
            'OS AA-0002 #4'
        };

        Test.startTest();
        List<String> paginado = nomes(percorrer('Ativo', 'Aberta', 'nome', 'asc', 3));
        // AA-0001 está "Em manutenção" mas não tem OS: a combinação não devolve nada.
        List<String> semResultado = nomes(percorrer('Em manutenção', 'Aberta', 'nome', 'asc', 50));
        Test.stopTest();

        Assert.areEqual(esperado, paginado);
        Assert.isTrue(semResultado.isEmpty());
    }

    // ------------------------------------------------------------------ validação

    @IsTest
    static void parametrosInvalidosDevolvemErroAmigavel() {
        Id frota = frotaId();
        String cursorPorNome = FrotaHierarquiaController.obterPagina(frota, null, null, 'nome', 'asc', null, 1).cursor;

        // { frotaId, statusViatura, statusOs, ordenarPor, direcao, cursor }
        Map<String, Object[]> casos = new Map<String, Object[]>{
            'frota nula' => new List<Object>{ null, null, null, 'nome', 'asc', null },
            'ordenação' => new List<Object>{ frota, null, null, 'Id; DELETE', 'asc', null },
            'direção' => new List<Object>{ frota, null, null, 'nome', 'cima', null },
            'cursor corrompido' => new List<Object>{ frota, null, null, 'nome', 'asc', '{not json' },
            'cursor de outra ordenação' => new List<Object>{ frota, null, null, 'data', 'asc', cursorPorNome },
            'cursor de outro filtro' => new List<Object>{ frota, 'Ativo', null, 'nome', 'asc', cursorPorNome }
        };

        Test.startTest();
        for (String caso : casos.keySet()) {
            Object[] p = casos.get(caso);
            try {
                FrotaHierarquiaController.obterPagina(
                    (Id) p[0],
                    (String) p[1],
                    (String) p[2],
                    (String) p[3],
                    (String) p[4],
                    (String) p[5],
                    10
                );
                Assert.fail('Devia ter falhado: ' + caso);
            } catch (AuraHandledException e) {
                Assert.isTrue(String.isNotBlank(e.getMessage()), 'Mensagem vazia: ' + caso);
            }
        }
        Test.stopTest();
    }

    @IsTest
    static void tamanhoDePaginaEhLimitado() {
        Test.startTest();
        Integer comZero = FrotaHierarquiaController.obterPagina(frotaId(), null, null, null, null, null, 0).linhas.size();
        Integer porOmissao = FrotaHierarquiaController.obterPagina(frotaId(), null, null, null, null, null, null).linhas.size();
        Integer exagerado = FrotaHierarquiaController.obterPagina(frotaId(), null, null, null, null, null, 100000).linhas.size();
        Test.stopTest();

        Assert.areEqual(1, comZero, 'Mínimo de 1 linha');
        Assert.areEqual(11, porOmissao, 'Valores por omissão: nome asc, 50 linhas');
        Assert.areEqual(11, exagerado, 'Tamanho acima do máximo é limitado, sem erro');
    }

    // ------------------------------------------------------------------ segurança (USER_MODE)

    @IsTest
    static void respeitaPermissoesDoUtilizador() {
        User semAcesso = criarUtilizador('sem');
        User comAcesso = criarUtilizador('com');
        System.runAs(new User(Id = UserInfo.getUserId())) {
            PermissionSet ps = [SELECT Id FROM PermissionSet WHERE Name = 'Gestao_de_Frotas'];
            insert new PermissionSetAssignment(AssigneeId = comAcesso.Id, PermissionSetId = ps.Id);
        }
        Id frota = frotaId();

        Test.startTest();
        System.runAs(semAcesso) {
            try {
                FrotaHierarquiaController.obterPagina(frota, null, null, 'nome', 'asc', null, 50);
                Assert.fail('Utilizador sem acesso aos objetos não deve ler registos');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().startsWith('Não foi possível carregar'));
            }
        }
        System.runAs(comAcesso) {
            Assert.areEqual(
                11,
                FrotaHierarquiaController.obterPagina(frota, null, null, 'nome', 'asc', null, 50).linhas.size()
            );
        }
        Test.stopTest();
    }

    private static User criarUtilizador(String sufixo) {
        Profile perfil = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce'];
        String unico = sufixo + System.now().getTime() + Crypto.getRandomInteger();
        User utilizador = new User(
            ProfileId = perfil.Id,
            LastName = 'Teste ' + sufixo,
            Email = unico + '@frota.test',
            Username = unico + '@frota.test',
            Alias = sufixo.left(8),
            TimeZoneSidKey = 'Europe/Lisbon',
            LocaleSidKey = 'pt_PT',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'pt_BR'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert utilizador;
        }
        return utilizador;
    }
}