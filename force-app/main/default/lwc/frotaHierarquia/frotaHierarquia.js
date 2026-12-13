import { LightningElement, api, wire } from 'lwc';
import { getObjectInfo, getPicklistValues } from 'lightning/uiObjectInfoApi';
import VIATURA_OBJECT from '@salesforce/schema/Viatura__c';
import ORDEM_OBJECT from '@salesforce/schema/Ordem_de_Servico__c';
import STATUS_VIATURA_FIELD from '@salesforce/schema/Viatura__c.Status__c';
import STATUS_ORDEM_FIELD from '@salesforce/schema/Ordem_de_Servico__c.Status__c';
import obterPagina from '@salesforce/apex/FrotaHierarquiaController.obterPagina';

/**
 * Limite de linhas mantidas no browser. A paginação no servidor tem custo constante,
 * mas o DOM não: acima disto pedimos ao utilizador que refine o filtro.
 */
export const MAX_LINHAS = 2000;

const TIPOS = {
    VIATURA: { label: 'Viatura', icone: 'utility:travel_and_places' },
    OS: { label: 'Ordem de Serviço', icone: 'utility:work_order_type' }
};

// fieldName da coluna -> valor de "ordenarPor" esperado pelo Apex
const ORDENACAO_POR_COLUNA = { nomeUrl: 'nome', data: 'data' };

const COLUNAS = [
    {
        label: 'Tipo',
        fieldName: 'tipoLabel',
        initialWidth: 170,
        cellAttributes: { iconName: { fieldName: 'tipoIcone' }, iconPosition: 'left' }
    },
    {
        label: 'Nome',
        fieldName: 'nomeUrl',
        type: 'url',
        sortable: true,
        typeAttributes: { label: { fieldName: 'nomeExibido' }, target: '_self' },
        cellAttributes: { class: { fieldName: 'classeNome' } }
    },
    {
        label: 'Registo pai',
        fieldName: 'paiUrl',
        type: 'url',
        typeAttributes: { label: { fieldName: 'paiNome' }, target: '_self' }
    },
    {
        label: 'Data',
        fieldName: 'data',
        type: 'date-local',
        sortable: true,
        initialWidth: 130,
        typeAttributes: { day: '2-digit', month: '2-digit', year: 'numeric' }
    },
    { label: 'Status', fieldName: 'status', initialWidth: 150 },
    { label: 'Modelo / Tipo de serviço', fieldName: 'detalhe' }
];

const urlRegisto = (id) => (id ? `/lightning/r/${id}/view` : null);

function formatarLinha(linha) {
    const tipo = TIPOS[linha.tipo] || { label: linha.tipo };
    const ehOrdem = linha.nivel > 0;
    return {
        ...linha,
        tipoLabel: tipo.label,
        tipoIcone: tipo.icone,
        nomeUrl: urlRegisto(linha.id),
        // A OS aparece indentada por baixo da sua viatura.
        nomeExibido: ehOrdem ? `↳ ${linha.nome}` : linha.nome,
        classeNome: ehOrdem ? 'slds-p-left_large' : 'slds-text-title_bold',
        paiUrl: urlRegisto(linha.paiId)
    };
}

function mensagemDeErro(erro) {
    return erro?.body?.message || erro?.message || 'Ocorreu um erro inesperado.';
}

export default class FrotaHierarquia extends LightningElement {
    @api recordId;
    @api tamanhoPagina = 50;

    colunas = COLUNAS;
    linhas = [];
    // Os dois filtros combinam-se (E): ex. OS "Em execução" de viaturas "Em manutenção".
    filtroStatusViatura = '';
    filtroStatusOs = '';
    ordenadoPor = 'nomeUrl';
    direcao = 'asc';

    carregando = false;
    temMais = true;
    limiteAtingido = false;
    erro;

    cursor = null;
    // Identifica o pedido em curso: respostas de pedidos anteriores (ex.: o utilizador mudou
    // o filtro enquanto a página carregava) são descartadas.
    pedidoAtual = 0;

    valoresStatusViatura = [];
    valoresStatusOrdem = [];

    // ---------------------------------------------------------------- picklists (UI API)

    @wire(getObjectInfo, { objectApiName: VIATURA_OBJECT })
    infoViatura;

    @wire(getObjectInfo, { objectApiName: ORDEM_OBJECT })
    infoOrdem;

    @wire(getPicklistValues, {
        recordTypeId: '$infoViatura.data.defaultRecordTypeId',
        fieldApiName: STATUS_VIATURA_FIELD
    })
    receberStatusViatura({ data }) {
        if (data) {
            this.valoresStatusViatura = data.values;
        }
    }

    @wire(getPicklistValues, {
        recordTypeId: '$infoOrdem.data.defaultRecordTypeId',
        fieldApiName: STATUS_ORDEM_FIELD
    })
    receberStatusOrdem({ data }) {
        if (data) {
            this.valoresStatusOrdem = data.values;
        }
    }

    get opcoesStatusViatura() {
        return [
            { label: 'Todos', value: '' },
            ...this.valoresStatusViatura.map((v) => ({ label: v.label, value: v.value }))
        ];
    }

    get opcoesStatusOs() {
        return [
            { label: 'Todos', value: '' },
            ...this.valoresStatusOrdem.map((v) => ({ label: v.label, value: v.value }))
        ];
    }

    // ---------------------------------------------------------------- ciclo de vida

    connectedCallback() {
        this.recarregar();
    }

    // ---------------------------------------------------------------- estado exibido

    get semRegistos() {
        return !this.carregando && !this.erro && this.linhas.length === 0;
    }

    get resumo() {
        const total = this.linhas.length.toLocaleString('pt-PT');
        if (this.limiteAtingido) {
            return `${total} registos carregados - limite atingido, refine os filtros para ver outros registos.`;
        }
        if (this.carregando && this.linhas.length === 0) {
            return 'A carregar…';
        }
        return this.temMais
            ? `${total} registos carregados - role para carregar mais.`
            : `${total} registos - todos carregados.`;
    }

    // ---------------------------------------------------------------- eventos

    handleFiltroViatura(event) {
        this.filtroStatusViatura = event.detail.value;
        this.recarregar();
    }

    handleFiltroOs(event) {
        this.filtroStatusOs = event.detail.value;
        this.recarregar();
    }

    handleOrdenacao(event) {
        const { fieldName, sortDirection } = event.detail;
        this.ordenadoPor = fieldName;
        this.direcao = sortDirection;
        this.recarregar();
    }

    handleCarregarMais() {
        this.carregarMais();
    }

    handleAtualizar() {
        this.recarregar();
    }

    // ---------------------------------------------------------------- dados

    /** Recomeça do início (novo filtro, nova ordenação ou atualização manual). */
    recarregar() {
        this.pedidoAtual++; // invalida qualquer pedido em curso
        this.linhas = [];
        this.cursor = null;
        this.temMais = true;
        this.limiteAtingido = false;
        this.erro = undefined;
        this.carregando = false;
        this.carregarMais();
    }

    async carregarMais() {
        if (this.carregando || !this.temMais || !this.recordId) {
            return;
        }
        if (this.linhas.length >= MAX_LINHAS) {
            this.temMais = false;
            this.limiteAtingido = true;
            return;
        }

        const pedido = ++this.pedidoAtual;
        this.carregando = true;
        try {
            const pagina = await obterPagina({
                frotaId: this.recordId,
                statusViatura: this.filtroStatusViatura || null,
                statusOs: this.filtroStatusOs || null,
                ordenarPor: ORDENACAO_POR_COLUNA[this.ordenadoPor] || 'nome',
                direcao: this.direcao,
                cursor: this.cursor,
                tamanhoPagina: this.tamanhoPagina
            });
            if (pedido !== this.pedidoAtual) {
                return; // resposta obsoleta
            }
            this.linhas = [...this.linhas, ...pagina.linhas.map(formatarLinha)];
            this.cursor = pagina.cursor;
            this.temMais = pagina.temMais;
        } catch (erro) {
            if (pedido === this.pedidoAtual) {
                this.erro = mensagemDeErro(erro);
                this.temMais = false;
            }
        } finally {
            if (pedido === this.pedidoAtual) {
                this.carregando = false;
            }
        }
    }
}