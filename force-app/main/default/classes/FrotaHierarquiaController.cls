/**
 * Controller do LWC frotaHierarquia: devolve, página a página, as viaturas de uma frota e,
 * logo abaixo de cada viatura, as suas ordens de serviço – numa única lista.
 *
 * PAGINAÇÃO POR KEYSET (seek), não por OFFSET:
 *  - OFFSET está limitado a 2.000 linhas e fica mais lento quanto mais fundo se vai;
 *  - o keyset continua "a partir do último registo visto" (valor de ordenação + Id como
 *    desempate), por isso o custo de cada página é constante – a página 1 e a página 2.000
 *    custam o mesmo.
 *
 * O cursor é opaco para o LWC (JSON) e guarda:
 *  - a última viatura emitida (valor de ordenação + Id);
 *  - se a página terminou a meio das OS de uma viatura, essa viatura e a última OS emitida.
 *
 * Cada chamada faz no máximo 2 queries:
 *  1. continuação das OS da viatura que ficou a meio (se existir);
 *  2. próximas viaturas, com as OS de cada uma numa subquery (LIMIT da subquery é por viatura).
 *
 * Não há contagem total: COUNT() em 100k+ linhas contaria para o limite de 50.000 linhas
 * consultadas por transação. O LWC recebe apenas "temMais".
 *
 * Segurança: queries em USER_MODE (CRUD, FLS e partilha do utilizador) e campos de
 * ordenação validados contra uma whitelist (sem SOQL injection).
 */
public with sharing class FrotaHierarquiaController {
    public static final String TIPO_VIATURA = 'VIATURA';
    public static final String TIPO_OS = 'OS';

    @TestVisible
    private static final Integer TAMANHO_PADRAO = 50;
    // Subquery com mais de 200 filhos não pode ser lida diretamente; com 100 (+1) ficamos longe disso.
    @TestVisible
    private static final Integer TAMANHO_MAXIMO = 100;

    private static final Map<String, String> CAMPO_ORDENACAO_VIATURA = new Map<String, String>{
        'nome' => 'Name',
        'data' => 'Data_de_Aquisicao__c'
    };
    private static final Map<String, String> CAMPO_ORDENACAO_OS = new Map<String, String>{
        'nome' => 'Name',
        'data' => 'Data_de_Abertura__c'
    };

    // ------------------------------------------------------------------ API pública

    /**
     * @param frotaId        registo da página (Frota__c)
     * @param statusViatura  null/'' = todas; senão, só viaturas com este status
     * @param statusOs       null/'' = todas; senão, só OS com este status (e só as viaturas que as têm)
     *                       Os dois filtros combinam-se (E): ex. OS "Em execução" de viaturas "Em manutenção".
     * @param ordenarPor     'nome' ou 'data'
     * @param direcao        'asc' ou 'desc'
     * @param cursor         null na primeira página; depois, o valor devolvido pela página anterior
     * @param tamanhoPagina  linhas por página (1..100, por omissão 50)
     */
    @AuraEnabled
    public static Pagina obterPagina(
        Id frotaId,
        String statusViatura,
        String statusOs,
        String ordenarPor,
        String direcao,
        String cursor,
        Integer tamanhoPagina
    ) {
        Parametros parametros = new Parametros(frotaId, statusViatura, statusOs, ordenarPor, direcao, tamanhoPagina);
        Cursor posicao = lerCursor(cursor, parametros);
        try {
            return new Paginador(parametros, posicao).proximaPagina();
        } catch (QueryException e) {
            // Ex.: utilizador sem acesso ao objeto/campo (USER_MODE).
            throw criarErro('Não foi possível carregar os registos: ' + e.getMessage());
        }
    }

    // ------------------------------------------------------------------ DTOs expostos ao LWC

    public class Pagina {
        @AuraEnabled
        public List<Linha> linhas = new List<Linha>();
        @AuraEnabled
        public String cursor;
        @AuraEnabled
        public Boolean temMais = false;
    }

    public class Linha {
        @AuraEnabled
        public Id id;
        @AuraEnabled
        public String tipo; // VIATURA | OS
        @AuraEnabled
        public Integer nivel; // 0 = viatura, 1 = OS (indentação no LWC)
        @AuraEnabled
        public String nome;
        @AuraEnabled
        public Date data;
        @AuraEnabled
        public String status;
        @AuraEnabled
        public String detalhe; // Modelo (viatura) ou Tipo de Serviço (OS)
        @AuraEnabled
        public Id paiId; // Frota (viatura) ou Viatura (OS)
        @AuraEnabled
        public String paiNome;
    }

    // ------------------------------------------------------------------ Paginação

    private class Paginador {
        private final Parametros parametros;
        private final Cursor posicao;
        private final Pagina pagina = new Pagina();
        private Integer restante;

        Paginador(Parametros parametros, Cursor posicao) {
            this.parametros = parametros;
            this.posicao = posicao;
            this.restante = parametros.tamanhoPagina;
        }

        Pagina proximaPagina() {
            Boolean parouNoMeio = continuarViaturaEmCurso();
            if (!parouNoMeio) {
                emitirProximasViaturas();
            }
            pagina.cursor = JSON.serialize(posicao);
            return pagina;
        }

        /** Passo 1: termina as OS da viatura que ficou a meio na página anterior. */
        private Boolean continuarViaturaEmCurso() {
            if (posicao.viaturaEmCurso == null) {
                return false;
            }
            List<Ordem_de_Servico__c> ordens = consultarContinuacaoOrdens(restante + 1);
            Integer emitidas = emitirOrdens(ordens, null);
            if (ordens.size() > emitidas) {
                pagina.temMais = true;
                return true;
            }
            posicao.limparViaturaEmCurso();
            return false;
        }

        /** Passo 2: próximas viaturas, cada uma seguida das suas OS. */
        private void emitirProximasViaturas() {
            // restante + 1 viaturas: a "extra" só serve para saber se existe mais alguma.
            for (Viatura__c viatura : consultarViaturas(restante + 1, restante + 1)) {
                if (restante == 0) {
                    pagina.temMais = true;
                    return;
                }
                adicionar(linhaDeViatura(viatura));
                posicao.ultimaViaturaValor = valorOrdenacao(viatura, parametros.campoViatura);
                posicao.ultimaViaturaId = viatura.Id;
                // Nova viatura: a posição das OS recomeça (não pode herdar a da viatura anterior).
                posicao.limparViaturaEmCurso();

                List<Ordem_de_Servico__c> ordens = viatura.Ordens_de_Servico__r;
                Integer emitidas = emitirOrdens(ordens, viatura);
                if (ordens.size() > emitidas) {
                    // Página cheia a meio das OS desta viatura: a próxima chamada continua daqui.
                    posicao.viaturaEmCurso = viatura.Id;
                    pagina.temMais = true;
                    return;
                }
            }
        }

        /** Emite OS enquanto houver espaço; devolve quantas emitiu e atualiza o cursor. */
        private Integer emitirOrdens(List<Ordem_de_Servico__c> ordens, Viatura__c viatura) {
            Integer emitidas = 0;
            for (Ordem_de_Servico__c ordem : ordens) {
                if (restante == 0) {
                    break;
                }
                adicionar(linhaDeOrdem(ordem, viatura));
                posicao.ultimaOsValor = valorOrdenacao(ordem, parametros.campoOs);
                posicao.ultimaOsId = ordem.Id;
                emitidas++;
            }
            return emitidas;
        }

        private void adicionar(Linha linha) {
            pagina.linhas.add(linha);
            restante--;
        }

        // ---------------------------------------------------------- Queries

        private List<Viatura__c> consultarViaturas(Integer limiteViaturas, Integer limiteOrdensPorViatura) {
            Map<String, Object> binds = new Map<String, Object>{ 'frotaId' => parametros.frotaId };
            List<String> filtros = new List<String>{ 'Frota__c = :frotaId' };

            if (parametros.statusViatura != null) {
                filtros.add('Status__c = :statusViatura');
                binds.put('statusViatura', parametros.statusViatura);
            }
            if (parametros.statusOs != null) {
                // Só viaturas com pelo menos uma OS no status pedido. Semi-join seletivo graças ao
                // lookup desnormalizado (indexado) Ordem_de_Servico__c.Frota__c.
                filtros.add(
                    'Id IN (SELECT Viatura__c FROM Ordem_de_Servico__c ' +
                    'WHERE Frota__c = :frotaId AND Status__c = :statusOs)'
                );
                binds.put('statusOs', parametros.statusOs);
            }
            if (posicao.ultimaViaturaId != null) {
                filtros.add(clausulaKeyset(parametros.campoViatura, 'ultimaViaturaValor', 'ultimaViaturaId'));
                binds.put('ultimaViaturaValor', converter(posicao.ultimaViaturaValor, parametros.campoViatura));
                binds.put('ultimaViaturaId', posicao.ultimaViaturaId);
            }

            String subqueryOrdens =
                '(SELECT ' + CAMPOS_OS + ' FROM Ordens_de_Servico__r' +
                (parametros.statusOs != null ? ' WHERE Status__c = :statusOs' : '') +
                ' ORDER BY ' + ordenacao(parametros.campoOs) +
                ' LIMIT ' + limiteOrdensPorViatura + ')';

            String soql =
                'SELECT Id, Name, Modelo__c, Status__c, Data_de_Aquisicao__c, Frota__c, Frota__r.Name, ' +
                subqueryOrdens +
                ' FROM Viatura__c WHERE ' + String.join(filtros, ' AND ') +
                ' ORDER BY ' + ordenacao(parametros.campoViatura) +
                ' LIMIT ' + limiteViaturas;

            return (List<Viatura__c>) Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE);
        }

        private List<Ordem_de_Servico__c> consultarContinuacaoOrdens(Integer limite) {
            Map<String, Object> binds = new Map<String, Object>{ 'viaturaId' => posicao.viaturaEmCurso };
            List<String> filtros = new List<String>{ 'Viatura__c = :viaturaId' };

            if (parametros.statusOs != null) {
                filtros.add('Status__c = :statusOs');
                binds.put('statusOs', parametros.statusOs);
            }
            if (posicao.ultimaOsId != null) {
                filtros.add(clausulaKeyset(parametros.campoOs, 'ultimaOsValor', 'ultimaOsId'));
                binds.put('ultimaOsValor', converter(posicao.ultimaOsValor, parametros.campoOs));
                binds.put('ultimaOsId', posicao.ultimaOsId);
            }

            String soql =
                'SELECT ' + CAMPOS_OS + ', Viatura__c, Viatura__r.Name' +
                ' FROM Ordem_de_Servico__c WHERE ' + String.join(filtros, ' AND ') +
                ' ORDER BY ' + ordenacao(parametros.campoOs) +
                ' LIMIT ' + limite;

            return (List<Ordem_de_Servico__c>) Database.queryWithBinds(soql, binds, AccessLevel.USER_MODE);
        }

        /** "Depois do último visto": (campo > v) OU (campo = v E Id > id) – ou < em ordem descendente. */
        private String clausulaKeyset(String campo, String bindValor, String bindId) {
            String op = parametros.descendente ? '<' : '>';
            return '(' + campo + ' ' + op + ' :' + bindValor +
                ' OR (' + campo + ' = :' + bindValor + ' AND Id ' + op + ' :' + bindId + '))';
        }

        /** Id como desempate garante uma ordem total e estável (essencial para o keyset). */
        private String ordenacao(String campo) {
            String dir = parametros.descendente ? 'DESC' : 'ASC';
            return campo + ' ' + dir + ', Id ' + dir;
        }
    }

    private static final String CAMPOS_OS = 'Id, Name, Status__c, Data_de_Abertura__c, Tipo_de_Servico__c';

    // ------------------------------------------------------------------ Parâmetros e cursor

    private class Parametros {
        final Id frotaId;
        final String statusViatura;
        final String statusOs;
        final String ordenarPor;
        final Boolean descendente;
        final String campoViatura;
        final String campoOs;
        final Integer tamanhoPagina;

        Parametros(
            Id frotaId,
            String statusViatura,
            String statusOs,
            String ordenarPor,
            String direcao,
            Integer tamanhoPagina
        ) {
            if (frotaId == null) {
                throw criarErro('O Id da frota é obrigatório.');
            }
            this.frotaId = frotaId;

            this.ordenarPor = String.isBlank(ordenarPor) ? 'nome' : ordenarPor.toLowerCase();
            if (!CAMPO_ORDENACAO_VIATURA.containsKey(this.ordenarPor)) {
                throw criarErro('Ordenação inválida: ' + ordenarPor);
            }
            this.campoViatura = CAMPO_ORDENACAO_VIATURA.get(this.ordenarPor);
            this.campoOs = CAMPO_ORDENACAO_OS.get(this.ordenarPor);

            String dir = String.isBlank(direcao) ? 'asc' : direcao.toLowerCase();
            if (dir != 'asc' && dir != 'desc') {
                throw criarErro('Direção inválida: ' + direcao);
            }
            this.descendente = dir == 'desc';

            // Valores usados apenas como bind variables (sem risco de injection); um status
            // inexistente simplesmente não devolve linhas.
            this.statusViatura = String.isBlank(statusViatura) ? null : statusViatura;
            this.statusOs = String.isBlank(statusOs) ? null : statusOs;

            Integer tamanho = tamanhoPagina == null ? TAMANHO_PADRAO : tamanhoPagina;
            this.tamanhoPagina = Math.max(1, Math.min(tamanho, TAMANHO_MAXIMO));
        }

        /** Identifica a consulta: um cursor só é válido para os mesmos frota/filtro/ordenação. */
        String assinatura() {
            return frotaId + '|' + statusViatura + '|' + statusOs + '|' + ordenarPor + '|' + descendente;
        }
    }

    @TestVisible
    private class Cursor {
        String assinatura;
        String ultimaViaturaValor;
        Id ultimaViaturaId;
        Id viaturaEmCurso;
        String ultimaOsValor;
        Id ultimaOsId;

        void limparViaturaEmCurso() {
            viaturaEmCurso = null;
            ultimaOsValor = null;
            ultimaOsId = null;
        }
    }

    private static Cursor lerCursor(String cursorJson, Parametros parametros) {
        if (String.isBlank(cursorJson)) {
            Cursor novo = new Cursor();
            novo.assinatura = parametros.assinatura();
            return novo;
        }
        Cursor lido;
        try {
            lido = (Cursor) JSON.deserialize(cursorJson, Cursor.class);
        } catch (JSONException e) {
            throw criarErro('Cursor inválido.');
        }
        if (lido.assinatura != parametros.assinatura()) {
            throw criarErro('O cursor não corresponde ao filtro/ordenação atuais. Recarregue a lista.');
        }
        return lido;
    }

    // ------------------------------------------------------------------ Utilitários

    private static Linha linhaDeViatura(Viatura__c viatura) {
        Linha linha = new Linha();
        linha.id = viatura.Id;
        linha.tipo = TIPO_VIATURA;
        linha.nivel = 0;
        linha.nome = viatura.Name;
        linha.data = viatura.Data_de_Aquisicao__c;
        linha.status = viatura.Status__c;
        linha.detalhe = viatura.Modelo__c;
        linha.paiId = viatura.Frota__c;
        linha.paiNome = viatura.Frota__r?.Name;
        return linha;
    }

    /** @param viatura viatura-pai já carregada (subquery) ou null (OS vem com Viatura__r). */
    private static Linha linhaDeOrdem(Ordem_de_Servico__c ordem, Viatura__c viatura) {
        Linha linha = new Linha();
        linha.id = ordem.Id;
        linha.tipo = TIPO_OS;
        linha.nivel = 1;
        linha.nome = ordem.Name;
        linha.data = ordem.Data_de_Abertura__c;
        linha.status = ordem.Status__c;
        linha.detalhe = ordem.Tipo_de_Servico__c;
        linha.paiId = viatura != null ? viatura.Id : ordem.Viatura__c;
        linha.paiNome = viatura != null ? viatura.Name : ordem.Viatura__r?.Name;
        return linha;
    }

    /** Valor de ordenação guardado no cursor como texto (Date -> yyyy-MM-dd). */
    private static String valorOrdenacao(SObject registo, String campo) {
        Object valor = registo.get(campo);
        return valor == null ? null : String.valueOf(valor);
    }

    /** Converte o texto do cursor de volta para o tipo do campo, para o bind da query. */
    private static Object converter(String valor, String campo) {
        if (valor == null) {
            return null;
        }
        return campo == 'Name' ? (Object) valor : (Object) Date.valueOf(valor);
    }

    private static AuraHandledException criarErro(String mensagem) {
        AuraHandledException erro = new AuraHandledException(mensagem);
        erro.setMessage(mensagem); // para que getMessage() funcione também nos testes
        return erro;
    }
}