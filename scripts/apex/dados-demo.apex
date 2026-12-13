// =====================================================================================
// Dados de demonstração: 3 frotas, ~280 viaturas, ~1.400 ordens de serviço.
//
// Executar:  sf apex run --file scripts/apex/dados-demo.apex --target-org <alias>
//
// Volume pensado para uma Developer Edition (5 MB de dados ≈ 2.500 registos de 2 KB).
// O script é idempotente: remove primeiro as frotas de demo (e as suas viaturas/OS)
// e volta a criá-las. Frotas criadas manualmente com outros nomes não são tocadas.
// =====================================================================================

Map<String, Integer> viaturasPorFrota = new Map<String, Integer>{
    'Frota Lisboa' => 200,
    'Frota Porto' => 60,
    'Frota Coimbra' => 20
};
Map<String, String> regiaoPorFrota = new Map<String, String>{
    'Frota Lisboa' => 'Sul',
    'Frota Porto' => 'Norte',
    'Frota Coimbra' => 'Centro'
};

// ---------------------------------------------------------------- limpeza (idempotência)
List<Frota__c> antigas = [SELECT Id FROM Frota__c WHERE Name IN :viaturasPorFrota.keySet()];
if (!antigas.isEmpty()) {
    // Viatura -> Frota é "Don't allow deletion": apagar primeiro as viaturas
    // (as OS vão em cascata pelo Master-Detail).
    delete [SELECT Id FROM Viatura__c WHERE Frota__c IN :antigas];
    delete antigas;
}

// ---------------------------------------------------------------- catálogos
List<String> modelos = new List<String>{
    'Volkswagen Golf', 'Volkswagen Polo', 'Volkswagen ID.4', 'Volkswagen ID.Buzz',
    'Volkswagen Transporter', 'Volkswagen Crafter', 'Volkswagen Caddy', 'Volkswagen T-Roc',
    'Audi A3', 'Audi Q4 e-tron', 'Škoda Octavia', 'Škoda Enyaq', 'SEAT Leon', 'CUPRA Born'
};
Map<String, List<String>> servicosPorTipo = new Map<String, List<String>>{
    'Preventiva' => new List<String>{ 'Troca de óleo e filtros', 'Substituição de pneus', 'Substituição de pastilhas de travão', 'Verificação de bateria' },
    'Corretiva' => new List<String>{ 'Reparação de carroçaria', 'Diagnóstico eletrónico', 'Substituição de embraiagem', 'Reparação do ar condicionado' },
    'Revisão' => new List<String>{ 'Revisão anual', 'Revisão dos 30.000 km', 'Inspeção periódica obrigatória' }
};
List<String> tipos = new List<String>(servicosPorTipo.keySet());
String letras = 'ABCDEFGHIJKLMNOPQRSTUVWXZ';

// ---------------------------------------------------------------- frotas
List<Frota__c> frotas = new List<Frota__c>();
for (String nome : viaturasPorFrota.keySet()) {
    frotas.add(new Frota__c(Name = nome, Regiao__c = regiaoPorFrota.get(nome), Status__c = 'Ativa'));
}
insert frotas;

// ---------------------------------------------------------------- viaturas
Set<String> matriculas = new Set<String>();
List<Viatura__c> viaturas = new List<Viatura__c>();
for (Frota__c frota : frotas) {
    for (Integer i = 0; i < viaturasPorFrota.get(frota.Name); i++) {
        // Matrícula portuguesa atual: AA-00-AA (única).
        String matricula;
        do {
            Integer a = Math.mod(Math.abs(Crypto.getRandomInteger()), 25);
            Integer b = Math.mod(Math.abs(Crypto.getRandomInteger()), 25);
            Integer c = Math.mod(Math.abs(Crypto.getRandomInteger()), 25);
            Integer d = Math.mod(Math.abs(Crypto.getRandomInteger()), 25);
            Integer n = Math.mod(Math.abs(Crypto.getRandomInteger()), 100);
            matricula = letras.substring(a, a + 1) + letras.substring(b, b + 1) + '-' +
                String.valueOf(n).leftPad(2, '0') + '-' +
                letras.substring(c, c + 1) + letras.substring(d, d + 1);
        } while (matriculas.contains(matricula));
        matriculas.add(matricula);

        Double sorteio = Math.random();
        String status = sorteio < 0.70 ? 'Ativo' : (sorteio < 0.90 ? 'Em manutenção' : 'Inativo');

        viaturas.add(new Viatura__c(
            Name = matricula,
            Frota__c = frota.Id,
            Modelo__c = modelos[Math.mod(Math.abs(Crypto.getRandomInteger()), modelos.size())],
            Status__c = status,
            // Aquisição nos últimos 3 anos.
            Data_de_Aquisicao__c = Date.today().addDays(-(Integer) Math.floor(Math.random() * 1095))
        ));
    }
}
insert viaturas;

// ---------------------------------------------------------------- ordens de serviço
List<Ordem_de_Servico__c> ordens = new List<Ordem_de_Servico__c>();
for (Viatura__c viatura : viaturas) {
    // 0 a 9 OS por viatura (média ≈ 5); ~10% das viaturas ficam sem OS.
    Integer quantidade = Math.random() < 0.10 ? 0 : 1 + (Integer) Math.floor(Math.random() * 9);
    Integer diasDesdeAquisicao = viatura.Data_de_Aquisicao__c.daysBetween(Date.today());

    for (Integer i = 0; i < quantidade; i++) {
        String tipo = tipos[Math.mod(Math.abs(Crypto.getRandomInteger()), tipos.size())];
        List<String> servicos = servicosPorTipo.get(tipo);
        Integer diasAtras = (Integer) Math.floor(Math.random() * (diasDesdeAquisicao + 1));
        Date abertura = Date.today().addDays(-diasAtras);

        // OS antigas estão quase todas fechadas; as recentes ainda em curso.
        Double sorteio = Math.random();
        String status;
        if (diasAtras > 60) {
            status = sorteio < 0.85 ? 'Concluída' : 'Cancelada';
        } else {
            status = sorteio < 0.50 ? 'Aberta' : (sorteio < 0.85 ? 'Em execução' : 'Concluída');
        }

        ordens.add(new Ordem_de_Servico__c(
            Name = servicos[Math.mod(Math.abs(Crypto.getRandomInteger()), servicos.size())],
            Viatura__c = viatura.Id, // Frota__c é preenchido pelo OrdemDeServicoTrigger
            Tipo_de_Servico__c = tipo,
            Status__c = status,
            Data_de_Abertura__c = abertura,
            Custo__c = Decimal.valueOf(50 + Math.floor(Math.random() * 2450)).setScale(2)
        ));
    }
}
insert ordens;

System.debug(LoggingLevel.ERROR, 'RESUMO frotas=' + frotas.size() + ' viaturas=' + viaturas.size() + ' ordens=' + ordens.size());
