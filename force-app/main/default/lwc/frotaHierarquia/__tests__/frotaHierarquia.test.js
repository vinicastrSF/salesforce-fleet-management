import { createElement } from '@lwc/engine-dom';
import FrotaHierarquia from 'c/frotaHierarquia';
import { getObjectInfo, getPicklistValues } from 'lightning/uiObjectInfoApi';
import obterPagina from '@salesforce/apex/FrotaHierarquiaController.obterPagina';

jest.mock(
    '@salesforce/apex/FrotaHierarquiaController.obterPagina',
    () => ({ default: jest.fn() }),
    { virtual: true }
);

const FROTA_ID = 'a00000000000001AAA';

const VIATURA = {
    id: 'a01000000000001AAA',
    tipo: 'VIATURA',
    nivel: 0,
    nome: 'AA-00-01',
    data: '2025-01-10',
    status: 'Ativo',
    detalhe: 'Modelo X',
    paiId: FROTA_ID,
    paiNome: 'Frota Lisboa'
};
const ORDEM = {
    id: 'a02000000000001AAA',
    tipo: 'OS',
    nivel: 1,
    nome: 'Troca de óleo',
    data: '2025-03-12',
    status: 'Aberta',
    detalhe: 'Preventiva',
    paiId: VIATURA.id,
    paiNome: VIATURA.nome
};
const VIATURA_2 = { ...VIATURA, id: 'a01000000000002AAA', nome: 'BB-00-02' };

// Espera que as promises pendentes (Apex mockado + re-render) terminem. Só usado nos testes.
// eslint-disable-next-line @lwc/lwc/no-async-operation
const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

async function criar() {
    const elemento = createElement('c-frota-hierarquia', { is: FrotaHierarquia });
    elemento.recordId = FROTA_ID;
    document.body.appendChild(elemento);
    await flush();
    return elemento;
}

const tabela = (el) => el.shadowRoot.querySelector('lightning-datatable');
const filtro = (el, nome) => el.shadowRoot.querySelector(`lightning-combobox[data-id="${nome}"]`);
const ultimaChamada = () => obterPagina.mock.calls[obterPagina.mock.calls.length - 1][0];

describe('c-frota-hierarquia', () => {
    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    it('carrega a primeira página com os parâmetros por omissão e formata a hierarquia', async () => {
        obterPagina.mockResolvedValue({ linhas: [VIATURA, ORDEM], cursor: 'c1', temMais: true });

        const el = await criar();

        expect(obterPagina).toHaveBeenCalledTimes(1);
        expect(ultimaChamada()).toEqual({
            frotaId: FROTA_ID,
            statusViatura: null,
            statusOs: null,
            ordenarPor: 'nome',
            direcao: 'asc',
            cursor: null,
            tamanhoPagina: 50
        });

        const [viatura, ordem] = tabela(el).data;
        expect(viatura.tipoLabel).toBe('Viatura');
        expect(viatura.nomeExibido).toBe('AA-00-01');
        expect(viatura.paiUrl).toBe(`/lightning/r/${FROTA_ID}/view`);
        expect(ordem.tipoLabel).toBe('Ordem de Serviço');
        expect(ordem.nomeExibido).toBe('↳ Troca de óleo');
        expect(ordem.classeNome).toBe('slds-p-left_large');
        expect(ordem.paiNome).toBe('AA-00-01');
        expect(tabela(el).enableInfiniteLoading).toBe(true);
    });

    it('na rolagem pede a página seguinte com o cursor e acrescenta as linhas', async () => {
        obterPagina
            .mockResolvedValueOnce({ linhas: [VIATURA, ORDEM], cursor: 'c1', temMais: true })
            .mockResolvedValueOnce({ linhas: [VIATURA_2], cursor: 'c2', temMais: false });
        const el = await criar();

        tabela(el).dispatchEvent(new CustomEvent('loadmore'));
        await flush();

        expect(ultimaChamada().cursor).toBe('c1');
        expect(tabela(el).data.map((l) => l.id)).toEqual([VIATURA.id, ORDEM.id, VIATURA_2.id]);
        expect(tabela(el).enableInfiniteLoading).toBe(false);
        expect(el.shadowRoot.querySelector('.resumo').textContent).toContain('todos carregados');
    });

    it('não volta a chamar o servidor quando já não há mais registos', async () => {
        obterPagina.mockResolvedValue({ linhas: [VIATURA], cursor: 'c1', temMais: false });
        const el = await criar();

        tabela(el).dispatchEvent(new CustomEvent('loadmore'));
        await flush();

        expect(obterPagina).toHaveBeenCalledTimes(1);
    });

    it('ao ordenar por data recomeça do início com a nova ordenação', async () => {
        obterPagina.mockResolvedValue({ linhas: [VIATURA], cursor: 'c1', temMais: true });
        const el = await criar();

        tabela(el).dispatchEvent(
            new CustomEvent('sort', { detail: { fieldName: 'data', sortDirection: 'desc' } })
        );
        await flush();

        expect(ultimaChamada()).toMatchObject({ ordenarPor: 'data', direcao: 'desc', cursor: null });
        expect(tabela(el).sortedBy).toBe('data');
        expect(tabela(el).data).toHaveLength(1); // linhas antigas foram descartadas
    });

    it('ao filtrar por status recomeça do início e combina os dois filtros', async () => {
        obterPagina.mockResolvedValue({ linhas: [VIATURA], cursor: 'c1', temMais: true });
        const el = await criar();

        filtro(el, 'filtroStatusViatura').dispatchEvent(
            new CustomEvent('change', { detail: { value: 'Em manutenção' } })
        );
        await flush();
        expect(ultimaChamada()).toMatchObject({ statusViatura: 'Em manutenção', statusOs: null, cursor: null });

        filtro(el, 'filtroStatusOs').dispatchEvent(new CustomEvent('change', { detail: { value: 'Em execução' } }));
        await flush();
        expect(ultimaChamada()).toMatchObject({
            statusViatura: 'Em manutenção',
            statusOs: 'Em execução',
            cursor: null
        });

        // "Todos" volta a enviar null
        filtro(el, 'filtroStatusViatura').dispatchEvent(new CustomEvent('change', { detail: { value: '' } }));
        await flush();
        expect(ultimaChamada()).toMatchObject({ statusViatura: null, statusOs: 'Em execução' });
    });

    it('descarta a resposta de um pedido antigo quando o filtro muda a meio', async () => {
        let resolverAntigo;
        obterPagina
            .mockResolvedValueOnce({ linhas: [VIATURA], cursor: 'c1', temMais: true })
            .mockImplementationOnce(() => new Promise((resolve) => (resolverAntigo = resolve)))
            .mockResolvedValueOnce({ linhas: [VIATURA_2], cursor: 'f1', temMais: false });
        const el = await criar();

        tabela(el).dispatchEvent(new CustomEvent('loadmore')); // fica pendente
        filtro(el, 'filtroStatusViatura').dispatchEvent(new CustomEvent('change', { detail: { value: 'Ativo' } }));
        await flush();
        resolverAntigo({ linhas: [ORDEM], cursor: 'c2', temMais: true });
        await flush();

        expect(tabela(el).data.map((l) => l.id)).toEqual([VIATURA_2.id]);
    });

    it('mostra a mensagem de erro do servidor', async () => {
        obterPagina.mockRejectedValue({ body: { message: 'Sem acesso' } });
        const el = await criar();

        expect(el.shadowRoot.querySelector('.erro').textContent).toContain('Sem acesso');
        expect(el.shadowRoot.querySelector('.vazio')).toBeNull();
    });

    it('mostra estado vazio quando a frota não tem registos', async () => {
        obterPagina.mockResolvedValue({ linhas: [], cursor: 'c1', temMais: false });
        const el = await criar();

        expect(el.shadowRoot.querySelector('.vazio')).not.toBeNull();
    });

    it('monta as opções de cada filtro a partir da picklist do seu objeto', async () => {
        obterPagina.mockResolvedValue({ linhas: [], cursor: 'c1', temMais: false });
        const el = await criar();

        getObjectInfo.emit({ defaultRecordTypeId: '012000000000000AAA' });
        getPicklistValues.emit({ values: [{ label: 'Ativo', value: 'Ativo' }] });
        await flush();

        for (const nome of ['filtroStatusViatura', 'filtroStatusOs']) {
            const opcoes = filtro(el, nome).options;
            expect(opcoes[0]).toEqual({ label: 'Todos', value: '' });
            expect(opcoes.map((o) => o.value)).toContain('Ativo');
        }
    });

    it('usa hífen simples no resumo', async () => {
        obterPagina.mockResolvedValue({ linhas: [VIATURA], cursor: 'c1', temMais: true });
        const el = await criar();

        const resumo = el.shadowRoot.querySelector('.resumo').textContent;
        expect(resumo).toBe('1 registos carregados - role para carregar mais.');
        expect(resumo).not.toContain('—');
    });
});
