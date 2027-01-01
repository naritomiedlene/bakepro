import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/cadastros/cupom_fiscal_config.dart';
import 'package:bakepro/pages/encomendas/encomenda_limite_config.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_categoria_config.dart';
import 'package:bakepro/pages/estoque/estoque_vence_config.dart';
import 'package:bakepro/pages/estoque/estoque_zerar_config.dart';
import 'package:bakepro/pages/pedidos/autorizacao_admin.dart';
import 'package:bakepro/services/area_entrega_service.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/item_custo_service.dart';
import 'package:flutter/services.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Configurações: setup do comportamento das funcionalidades, por empresa
/// (menu de Cadastros operacionais; somente administradores A/E).
/// Cada opção é gravada ao ligar/desligar.
class ConfiguracoesPage extends StatefulWidget {
  const ConfiguracoesPage({super.key});

  @override
  State<ConfiguracoesPage> createState() => _ConfiguracoesPageState();
}

class _ConfiguracoesPageState extends State<ConfiguracoesPage> {
  bool _carregando = true;
  final Map<String, bool> _valores = {};

  /// Papel da comanda e do pedido impresso, por chave de configuração.
  final Map<String, String> _papeis = {};
  static const _chavesPapel = [ConfiguracaoService.pedidoComandaFormato, ConfiguracaoService.pedidoImpressaoFormato];
  final Set<String> _salvando = {};
  List<CidadeAtendida> _cidades = const [];
  bool _salvandoCidades = false;

  // Raio de entrega e local da confeitaria.
  final _raio = TextEditingController();
  double? _raioSalvo;
  double? _origemLat;
  double? _origemLon;
  bool _salvandoRaio = false;
  bool _localizandoOrigem = false;
  // Avisos da área de entrega: aparecem dentro da seção, junto do controle
  // (o aviso flutuante no rodapé cobria os botões desta seção).
  _Aviso? _avisoCidades;
  _Aviso? _avisoRaio;
  _Aviso? _avisoOrigem;

  // Período do custo médio ponderado dos itens (dias).
  final _custoMedioDias = TextEditingController();
  int _custoMedioDiasSalvo = ConfiguracaoService.custoMedioDiasPadrao;
  bool _salvandoCustoMedio = false;
  _Aviso? _avisoCustoMedio;

  // Prazo (dias) para o pedido a receber contar como atrasado.
  final _atrasoDias = TextEditingController();
  int _atrasoDiasSalvo = ConfiguracaoService.receberAtrasoDiasPadrao;
  bool _salvandoAtraso = false;
  _Aviso? _avisoAtraso;

  // Margem de segurança (%) do frete cotado no app de entrega.
  final _margemFrete = TextEditingController();
  num _margemFreteSalva = 0;
  bool _salvandoMargem = false;
  _Aviso? _avisoMargem;

  static const _chaves = [
    ConfiguracaoService.fornecedorCnpjObrigatorio,
    ConfiguracaoService.fornecedorRazaoSocialObrigatoria,
    ConfiguracaoService.estoqueItensControlado,
    ConfiguracaoService.estoqueProdutosControlado,
  ];

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _raio.dispose();
    _custoMedioDias.dispose();
    _atrasoDias.dispose();
    _margemFrete.dispose();
    super.dispose();
  }

  static String _kmTexto(double? km) {
    if (km == null) return '';
    final t = km == km.roundToDouble() ? km.toStringAsFixed(0) : km.toString();
    return t.replaceAll('.', ',');
  }

  Future<void> _carregar() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    // A primeira leitura recarrega do banco; as demais usam o cache já atualizado.
    final valores = <String, bool>{};
    for (final (i, chave) in _chaves.indexed) {
      valores[chave] = await ConfiguracaoService.lerBool(empresaId, chave, forcar: i == 0);
    }
    final area = await AreaEntrega.carregar(empresaId);
    final papeis = <String, String>{
      for (final chave in _chavesPapel)
        chave: await ConfiguracaoService.lerTexto(empresaId, chave) == ConfiguracaoService.papelA4
            ? ConfiguracaoService.papelA4
            : ConfiguracaoService.papelBobina80,
    };
    final custoMedioDias = await ConfiguracaoService.lerCustoMedioDias(empresaId);
    final atrasoDias = await ConfiguracaoService.lerReceberAtrasoDias(empresaId);
    final margemFrete = await ConfiguracaoService.lerFreteMargemPct(empresaId);
    if (!mounted) return;
    setState(() {
      _margemFreteSalva = margemFrete;
      _margemFrete.text = _kmTexto(margemFrete.toDouble());
      _atrasoDiasSalvo = atrasoDias;
      _atrasoDias.text = '$atrasoDias';
      _custoMedioDiasSalvo = custoMedioDias;
      _custoMedioDias.text = '$custoMedioDias';
      _papeis.addAll(papeis);
      _cidades = area.cidades;
      _raioSalvo = area.raioKm;
      _raio.text = _kmTexto(area.raioKm);
      _origemLat = area.origemLat;
      _origemLon = area.origemLon;
      _valores.addAll(valores);
      _carregando = false;
    });
  }

  Future<void> _alterar(String chave, bool valor) async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final anterior = _valores[chave];
    setState(() {
      _valores[chave] = valor;
      _salvando.add(chave);
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ConfiguracaoService.gravarBool(empresaId, chave, valor);
      messenger.showSnackBar(const SnackBar(content: Text('Configuração salva.')));
    } catch (e) {
      debugPrint('ConfiguracoesPage: falha ao gravar $chave=$valor: $e');
      if (mounted) setState(() => _valores[chave] = anterior ?? !valor);
      messenger.showSnackBar(const SnackBar(content: Text('Não foi possível salvar a configuração.')));
    } finally {
      if (mounted) setState(() => _salvando.remove(chave));
    }
  }

  Future<void> _alterarPapel(String chave, String formato) async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final anterior = _papeis[chave];
    setState(() {
      _papeis[chave] = formato;
      _salvando.add(chave);
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ConfiguracaoService.gravarTexto(empresaId, chave, formato);
      messenger.showSnackBar(const SnackBar(content: Text('Configuração salva.')));
    } catch (e) {
      debugPrint('ConfiguracoesPage: falha ao gravar $chave=$formato: $e');
      if (mounted) setState(() => _papeis[chave] = anterior ?? ConfiguracaoService.papelBobina80);
      messenger.showSnackBar(const SnackBar(content: Text('Não foi possível salvar a configuração.')));
    } finally {
      if (mounted) setState(() => _salvando.remove(chave));
    }
  }

  /// Papel da comanda ou do pedido impresso: bobina de 80 mm (padrão) ou A4.
  Widget _opcaoPapel(BuildContext context, {required String chave, required String titulo}) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final papel = _papeis[chave] ?? ConfiguracaoService.papelBobina80;
    final bobina = papel == ConfiguracaoService.papelBobina80;
    Widget seletor(bool estreita) => SegmentedButton<String>(
          segments: [
            ButtonSegment(
              value: ConfiguracaoService.papelBobina80,
              icon: estreita ? null : const Icon(Icons.receipt_long_rounded),
              label: const Text('BOBINA 80 MM', maxLines: 1, softWrap: false),
            ),
            ButtonSegment(
              value: ConfiguracaoService.papelA4,
              icon: estreita ? null : const Icon(Icons.description_rounded),
              label: const Text('FOLHA A4', maxLines: 1, softWrap: false),
            ),
          ],
          selected: {papel},
          showSelectedIcon: false,
          onSelectionChanged: _salvando.contains(chave) ? null : (v) => _alterarPapel(chave, v.first),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      child: LayoutBuilder(builder: (context, c) {
        final texto = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(titulo, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(
              bobina
                  ? 'Sai no formato da impressora térmica de 80 mm (cupom), com a altura do conteúdo.'
                  : 'Sai em folha A4, para impressora comum.',
              style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        );
        if (c.maxWidth < 600) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [texto, const SizedBox(height: AppSpacing.sm), SizedBox(width: double.infinity, child: seletor(true))],
          );
        }
        return Row(children: [Expanded(child: texto), const SizedBox(width: AppSpacing.md), seletor(false)]);
      }),
    );
  }

  int? get _custoMedioDiasDigitado => int.tryParse(_custoMedioDias.text.trim());

  Future<void> _salvarCustoMedioDias() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final dias = _custoMedioDiasDigitado;
    if (dias == null || dias < 1 || dias > 3650) {
      setState(() => _avisoCustoMedio = const _Aviso('Informe o período em dias, de 1 a 3650 (padrão: 90).', erro: true));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _salvandoCustoMedio = true;
      _avisoCustoMedio = null;
    });
    try {
      await ConfiguracaoService.gravarTexto(empresaId, ConfiguracaoService.custoMedioDias, '$dias');
      // O médio dos itens usa o período novo (não muda o custo em uso nas receitas).
      try {
        await ItemCustoService.recalcularEmpresa(empresaId);
      } catch (e) {
        debugPrint('ConfiguracoesPage: falha ao recalcular o custo médio: $e');
      }
      if (!mounted) return;
      setState(() {
        _custoMedioDiasSalvo = dias;
        _custoMedioDias.text = '$dias';
        _avisoCustoMedio = _Aviso('Período do custo médio salvo: $dias ${dias == 1 ? 'dia' : 'dias'}.');
      });
    } catch (e) {
      debugPrint('ConfiguracoesPage: falha ao gravar período do custo médio: $e');
      if (mounted) setState(() => _avisoCustoMedio = const _Aviso('Não foi possível salvar o período.', erro: true));
    } finally {
      if (mounted) setState(() => _salvandoCustoMedio = false);
    }
  }

  /// Período (dias) das compras usadas no custo médio ponderado dos itens.
  Widget _custoMedio(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final alterado = _custoMedioDiasDigitado != _custoMedioDiasSalvo;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Período do custo médio ponderado', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            'O custo médio de cada item é a média das compras dos últimos dias informados aqui, '
            'pesada pela quantidade comprada. Padrão: ${ConfiguracaoService.custoMedioDiasPadrao} dias.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _custoMedioDias,
                  enabled: !_salvandoCustoMedio,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                  onChanged: (_) => setState(() => _avisoCustoMedio = null),
                  onSubmitted: (_) => _salvarCustoMedioDias(),
                  decoration: const InputDecoration(labelText: 'Período', suffixText: 'dias', hintText: 'ex.: 90'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: FilledButton.tonal(
                  onPressed: _salvandoCustoMedio || !alterado ? null : _salvarCustoMedioDias,
                  child: const Text('Salvar período'),
                ),
              ),
            ],
          ),
          if (_avisoCustoMedio != null) ...[
            const SizedBox(height: 4),
            _avisoCustoMedio!.build(context),
          ],
        ],
      ),
    );
  }

  int? get _atrasoDiasDigitado => int.tryParse(_atrasoDias.text.trim());

  Future<void> _salvarAtrasoDias() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final dias = _atrasoDiasDigitado;
    if (dias == null || dias < 0 || dias > 365) {
      setState(() => _avisoAtraso = const _Aviso('Informe o prazo em dias, de 0 a 365 (padrão: 7).', erro: true));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _salvandoAtraso = true;
      _avisoAtraso = null;
    });
    try {
      await ConfiguracaoService.gravarTexto(empresaId, ConfiguracaoService.receberAtrasoDias, '$dias');
      if (!mounted) return;
      setState(() {
        _atrasoDiasSalvo = dias;
        _atrasoDias.text = '$dias';
        _avisoAtraso = _Aviso('Prazo salvo: atrasado depois de $dias ${dias == 1 ? 'dia' : 'dias'}.');
      });
    } catch (e) {
      debugPrint('ConfiguracoesPage: falha ao gravar prazo de atraso: $e');
      if (mounted) setState(() => _avisoAtraso = const _Aviso('Não foi possível salvar o prazo.', erro: true));
    } finally {
      if (mounted) setState(() => _salvandoAtraso = false);
    }
  }

  /// Prazo (dias) para o pedido despachado e não pago contar como atrasado.
  Widget _atrasoReceber(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final alterado = _atrasoDiasDigitado != _atrasoDiasSalvo;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Prazo para pedido a receber atrasado', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            'Pedido despachado e ainda não pago fica em vermelho na lista depois destes dias, '
            'contados da data e hora em que o pedido foi despachado. '
            'Padrão: ${ConfiguracaoService.receberAtrasoDiasPadrao} dias.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _atrasoDias,
                  enabled: !_salvandoAtraso,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                  onChanged: (_) => setState(() => _avisoAtraso = null),
                  onSubmitted: (_) => _salvarAtrasoDias(),
                  decoration: const InputDecoration(labelText: 'Prazo', suffixText: 'dias', hintText: 'ex.: 7'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: FilledButton.tonal(
                  onPressed: _salvandoAtraso || !alterado ? null : _salvarAtrasoDias,
                  child: const Text('Salvar prazo'),
                ),
              ),
            ],
          ),
          if (_avisoAtraso != null) ...[
            const SizedBox(height: 4),
            _avisoAtraso!.build(context),
          ],
        ],
      ),
    );
  }

  Future<void> _salvarMargemFrete() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final pct = parsePtBrNumber(_margemFrete.text);
    if (pct == null || pct < 0 || pct > 100) {
      setState(() => _avisoMargem = const _Aviso('Informe a margem em %, de 0 a 100 (0 = sem margem).', erro: true));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _salvandoMargem = true;
      _avisoMargem = null;
    });
    try {
      await ConfiguracaoService.gravarTexto(empresaId, ConfiguracaoService.freteMargemPct, '$pct');
      if (!mounted) return;
      setState(() {
        _margemFreteSalva = pct;
        _margemFrete.text = _kmTexto(pct.toDouble());
        _avisoMargem = _Aviso('Margem salva: ${_margemFrete.text}%.');
      });
    } catch (e) {
      debugPrint('ConfiguracoesPage: falha ao gravar margem do frete: $e');
      if (mounted) setState(() => _avisoMargem = const _Aviso('Não foi possível salvar a margem.', erro: true));
    } finally {
      if (mounted) setState(() => _salvandoMargem = false);
    }
  }

  /// Margem (%) somada ao frete cotado na Lalamove/Uber Direct.
  Widget _margemDoFrete(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final alterado = parsePtBrNumber(_margemFrete.text) != _margemFreteSalva;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Margem de segurança do frete', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            'Somada ao frete cotado na Lalamove ou Uber Direct, para cobrir aumento do valor ao chamar o entregador. '
            'Já vem preenchida no pedido novo e pode ser mudada em cada pedido. Padrão: 0% (sem margem).',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _margemFrete,
                  enabled: !_salvandoMargem,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(5)],
                  onChanged: (_) => setState(() => _avisoMargem = null),
                  onSubmitted: (_) => _salvarMargemFrete(),
                  decoration: const InputDecoration(labelText: 'Margem', suffixText: '%', hintText: 'ex.: 10'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: FilledButton.tonal(
                  onPressed: _salvandoMargem || !alterado ? null : _salvarMargemFrete,
                  child: const Text('Salvar'),
                ),
              ),
            ],
          ),
          if (_avisoMargem != null) ...[
            const SizedBox(height: 4),
            _avisoMargem!.build(context),
          ],
        ],
      ),
    );
  }

  Future<void> _gravarCidades(List<CidadeAtendida> novas, String mensagem) async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final anteriores = _cidades;
    setState(() {
      _cidades = novas;
      _salvandoCidades = true;
    });
    try {
      await AreaEntrega.gravar(empresaId, novas);
      if (mounted) setState(() => _avisoCidades = _Aviso(mensagem));
    } catch (e) {
      debugPrint('ConfiguracoesPage: falha ao gravar área de entrega: $e');
      if (mounted) {
        setState(() {
          _cidades = anteriores;
          _avisoCidades = const _Aviso('Não foi possível salvar a área de entrega.', erro: true);
        });
      }
    } finally {
      if (mounted) setState(() => _salvandoCidades = false);
    }
  }

  Future<void> _adicionarCidade() async {
    final nova = await showDialog<CidadeAtendida>(context: context, builder: (_) => const _NovaCidadeDialog());
    if (nova == null || !mounted) return;
    final existente = _cidades.where((c) => c.chave == nova.chave).firstOrNull;
    if (existente != null) {
      setState(() => _avisoCidades = _Aviso('${existente.rotulo} já está na área de entrega.', erro: true));
      return;
    }
    final novas = [..._cidades, nova]..sort((a, b) => chaveOrdenacaoAlfabetica(a.rotulo).compareTo(chaveOrdenacaoAlfabetica(b.rotulo)));
    await _gravarCidades(novas, '${nova.rotulo} incluída na área de entrega.');
  }

  Future<void> _removerCidade(CidadeAtendida cidade) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remover cidade'),
        content: Text(
          'Remover ${cidade.rotulo} da área de entrega?\n\n'
          'Os endereços de clientes dessa cidade passarão a aparecer como fora da área.'
          '${_cidades.length == 1 ? ' Sem nenhuma cidade na lista, a entrega fica liberada para qualquer cidade.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Remover')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _gravarCidades(_cidades.where((c) => c.chave != cidade.chave).toList(), '${cidade.rotulo} removida da área de entrega.');
  }

  double? get _raioDigitado {
    final t = _raio.text.trim().replaceAll(',', '.');
    if (t.isEmpty) return null;
    return double.tryParse(t);
  }

  Future<void> _salvarRaio() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final texto = _raio.text.trim();
    final km = _raioDigitado;
    if (texto.isNotEmpty && (km == null || km <= 0 || km > 200)) {
      setState(() => _avisoRaio = const _Aviso('Informe o raio em km (ex.: 8 ou 7,5), entre 0 e 200. Vazio = sem limite.', erro: true));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _salvandoRaio = true;
      _avisoRaio = null;
    });
    try {
      await AreaEntrega.gravarRaio(empresaId, km);
      if (!mounted) return;
      setState(() {
        _raioSalvo = km;
        _raio.text = _kmTexto(km);
      });
      setState(() => _avisoRaio = _Aviso(km == null ? 'Raio removido: sem limite de distância.' : 'Raio de entrega salvo: ${AreaEntrega.formatarKm(km)}.'));
    } catch (e) {
      debugPrint('ConfiguracoesPage: falha ao gravar raio: $e');
      if (mounted) setState(() => _avisoRaio = const _Aviso('Não foi possível salvar o raio.', erro: true));
    } finally {
      if (mounted) setState(() => _salvandoRaio = false);
    }
  }

  /// Busca latitude/longitude do endereço cadastrado da empresa e grava como
  /// local da confeitaria (ponto de partida do raio).
  Future<void> _localizarConfeitaria() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    setState(() {
      _localizandoOrigem = true;
      _avisoOrigem = null;
    });
    try {
      final geo = await AreaEntrega.localizarConfeitaria(empresaId);
      if (!mounted) return;
      setState(() {
        _origemLat = double.parse(geo.latitudeTexto);
        _origemLon = double.parse(geo.longitudeTexto);
        _avisoOrigem = _Aviso('Local da confeitaria salvo. ${geo.descricaoPrecisao}');
      });
    } on LocalizacaoConfeitariaException catch (e) {
      if (mounted) setState(() => _avisoOrigem = _Aviso(e.mensagem, erro: true));
    } catch (e) {
      debugPrint('ConfiguracoesPage: falha ao localizar a confeitaria: $e');
      if (mounted) setState(() => _avisoOrigem = const _Aviso('Não foi possível localizar agora. Tente novamente.', erro: true));
    } finally {
      if (mounted) setState(() => _localizandoOrigem = false);
    }
  }

  Widget _raioEntrega(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final temOrigem = _origemLat != null && _origemLon != null;
    final raioAlterado = _raioDigitado != _raioSalvo || (_raio.text.trim().isNotEmpty && _raioDigitado == null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Raio de entrega', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            'Distância máxima, em linha reta, da confeitaria até o endereço. Vale junto com as cidades atendidas. '
            'Vazio = sem limite de distância.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _raio,
                  enabled: !_salvandoRaio,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]')), LengthLimitingTextInputFormatter(6)],
                  onChanged: (_) => setState(() => _avisoRaio = null),
                  onSubmitted: (_) => _salvarRaio(),
                  decoration: const InputDecoration(labelText: 'Raio', suffixText: 'km', hintText: 'ex.: 8'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: FilledButton.tonal(
                  onPressed: _salvandoRaio || !raioAlterado ? null : _salvarRaio,
                  child: const Text('Salvar raio'),
                ),
              ),
            ],
          ),
          if (_avisoRaio != null) ...[
            const SizedBox(height: 4),
            _avisoRaio!.build(context),
          ],
          const SizedBox(height: AppSpacing.md),
          const Text('Local da confeitaria', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            temOrigem
                ? 'Lat. ${_origemLat!.toStringAsFixed(7)} • Long. ${_origemLon!.toStringAsFixed(7)}'
                : 'Ainda não definido: o raio só passa a valer depois de localizar a confeitaria.',
            style: t.bodyMedium?.copyWith(color: temOrigem ? cs.onSurface : cs.error),
          ),
          if (_avisoOrigem != null) ...[
            const SizedBox(height: 4),
            _avisoOrigem!.build(context),
          ],
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: _localizandoOrigem ? null : _localizarConfeitaria,
            icon: _localizandoOrigem
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.my_location_rounded),
            label: Text(temOrigem ? 'Localizar de novo pelo endereço da empresa' : 'Localizar pelo endereço da empresa'),
          ),
        ],
      ),
    );
  }

  Widget _areaEntrega(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Cidades atendidas', style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            _cidades.isEmpty
                ? 'Nenhuma cidade cadastrada: a entrega é aceita em qualquer cidade.'
                : 'Endereço de entrega fora destas cidades é bloqueado; só administradores podem salvar mesmo assim, '
                    'e o endereço fica marcado como "Fora da área".',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final c in _cidades)
                InputChip(
                  label: Text(c.rotulo),
                  avatar: Icon(Icons.location_city_rounded, size: 18, color: cs.primary),
                  onDeleted: _salvandoCidades ? null : () => _removerCidade(c),
                  deleteButtonTooltipMessage: 'Remover ${c.rotulo}',
                ),
              OutlinedButton.icon(
                onPressed: _salvandoCidades ? null : _adicionarCidade,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Adicionar cidade'),
              ),
            ],
          ),
          if (_avisoCidades != null) ...[
            const SizedBox(height: AppSpacing.sm),
            _avisoCidades!.build(context),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final session = context.watch<AppSessionController>();

    Widget corpo;
    if (!session.isAdminEmpresa) {
      corpo = Text(
        'Somente administradores podem alterar as configurações.',
        style: Theme.of(context).textTheme.bodyLarge,
      );
    } else if (_carregando) {
      corpo = const Center(child: Padding(padding: AppSpacing.paddingLg, child: CircularProgressIndicator()));
    } else {
      corpo = ListView(
        // Folga no fim: o aviso flutuante (rodapé) não cobre o último botão.
        padding: const EdgeInsets.only(bottom: 96),
        children: [
          _SecaoConfiguracao(
            icon: Icons.local_shipping_rounded,
            titulo: 'Cadastro de Fornecedor',
            opcoes: [
              _opcao(
                ConfiguracaoService.fornecedorCnpjObrigatorio,
                'CNPJ obrigatório',
                'Ligado: o campo CNPJ aparece no cadastro e na edição do fornecedor (pessoa jurídica) e precisa ser preenchido. '
                    'Desligado: o campo não aparece.',
              ),
              _opcao(
                ConfiguracaoService.fornecedorRazaoSocialObrigatoria,
                'Razão social obrigatória',
                'Ligado: o campo Razão social aparece no cadastro e na edição do fornecedor e precisa ser preenchido. '
                    'Desligado: o campo não aparece.',
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _SecaoConfiguracao(
            icon: Icons.price_change_rounded,
            titulo: 'Custo dos itens',
            opcoes: [_custoMedio(context)],
          ),
          const SizedBox(height: AppSpacing.md),
          _SecaoConfiguracao(
            icon: Icons.inventory_rounded,
            titulo: 'Controle de estoque',
            opcoes: [
              _opcaoEstoque(
                ConfiguracaoService.estoqueItensControlado,
                'Estoque de itens',
                movimentados: 'ingredientes, materiais, embalagens e itens de revenda',
                semControle: 'Compras não entram no estoque. Produzir e embalar baixam o que tiver saldo e não são barrados se faltar.',
                comControle: 'Compras concluídas entram no estoque. Produzir ou embalar sem estoque suficiente dos itens usados é barrado.',
              ),
              _opcaoEstoque(
                ConfiguracaoService.estoqueProdutosControlado,
                'Estoque de produtos',
                movimentados: 'produtos',
                semControle: 'Embalar baixa o que tiver saldo e não é barrado se faltar produto.',
                comControle: 'Embalar um pedido sem estoque suficiente dos produtos é barrado.',
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.sm),
                child: AvisoEncomenda(
                  'Ligue no mesmo dia em que fizer a contagem inicial. Se faltar contar algo, o app vai barrar a produção ou a embalagem.',
                ),
              ),
              const EstoqueVenceConfig(),
              const EstoqueCategoriaConfig(),
              EstoqueZerarConfig(
                controlado: (_valores[ConfiguracaoService.estoqueItensControlado] ?? false) ||
                    (_valores[ConfiguracaoService.estoqueProdutosControlado] ?? false),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          _SecaoConfiguracao(
            icon: Icons.receipt_long_rounded,
            titulo: 'Pedidos',
            opcoes: [
              _opcaoPapel(context, chave: ConfiguracaoService.pedidoComandaFormato, titulo: 'Comanda de embalagem'),
              _opcaoPapel(context, chave: ConfiguracaoService.pedidoImpressaoFormato, titulo: 'Impressão do pedido (cliente)'),
              _atrasoReceber(context),
              _margemDoFrete(context),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          const _SecaoConfiguracao(
            icon: Icons.cake_rounded,
            titulo: 'Encomendas',
            opcoes: [EncomendaLimiteConfig()],
          ),
          const SizedBox(height: AppSpacing.md),
          _SecaoConfiguracao(
            icon: Icons.delivery_dining_rounded,
            titulo: 'Área de entrega',
            opcoes: [_areaEntrega(context), _raioEntrega(context)],
          ),
          const SizedBox(height: AppSpacing.md),
          const _SecaoConfiguracao(
            icon: Icons.receipt_rounded,
            titulo: 'Cupom fiscal',
            opcoes: [CupomFiscalConfig()],
          ),
        ],
      );
    }

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  onPressed: () => context.canPop() ? context.pop() : context.go('/cadastros-operacional'),
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: 'Voltar para o menu',
                ),
                const AjudaBotao('configuracoes'),
              ],
            ),
            Text('Configurações', style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.headlineSmall)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Defina como as funcionalidades se comportam para a sua empresa. As alterações são salvas na hora.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
            ),
            const SizedBox(height: AppSpacing.md),
            Expanded(child: corpo),
          ],
        ),
      ),
    );
  }

  /// Passar de COM CONTROLE para SEM CONTROLE: avisa o que muda e só grava
  /// depois de conferir e-mail e senha de um administrador.
  Future<void> _desligarControleEstoque(String chave, String titulo, String movimentados) async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final admin = await mostrarAutorizacaoAdmin(
      context,
      titulo: '$titulo: passar para SEM CONTROLE',
      texto: 'Atenção: com SEM CONTROLE, o estoque de $movimentados não será mais atualizado nas movimentações '
          'de entrada e saída, e o saldo deixará de acompanhar o que acontece de fato.\n\n'
          'Para autorizar esta mudança, informe o e-mail e a senha de um administrador.',
      confirmar: 'Autorizar',
      empresaId: empresaId,
    );
    if (admin == null || !mounted) return;
    await _alterar(chave, false);
  }

  /// Opção de estoque: "Sem controle" / "Com controle" (padrão: sem controle).
  /// [movimentados] entra no aviso ao desligar o controle (ex.: "produtos").
  Widget _opcaoEstoque(
    String chave,
    String titulo, {
    required String movimentados,
    required String semControle,
    required String comControle,
  }) {
    final salvando = _salvando.contains(chave);
    final controlado = _valores[chave] ?? false;
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    // Tela estreita: sem ícones, para o texto caber numa linha.
    Widget seletor(bool estreita) => SegmentedButton<bool>(
          segments: [
            ButtonSegment(
              value: false,
              icon: estreita ? null : const Icon(Icons.lock_open_rounded),
              label: const Text('SEM CONTROLE', maxLines: 1, softWrap: false),
            ),
            ButtonSegment(
              value: true,
              icon: estreita ? null : const Icon(Icons.lock_rounded),
              label: const Text('COM CONTROLE', maxLines: 1, softWrap: false),
            ),
          ],
          selected: {controlado},
          showSelectedIcon: false,
          onSelectionChanged: salvando
              ? null
              : (v) => controlado && !v.first ? _desligarControleEstoque(chave, titulo, movimentados) : _alterar(chave, v.first),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      child: LayoutBuilder(builder: (context, c) {
        final texto = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(titulo, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(controlado ? comControle : semControle, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
          ],
        );
        // Tela estreita: seletor abaixo do texto.
        if (c.maxWidth < 600) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [texto, const SizedBox(height: AppSpacing.sm), SizedBox(width: double.infinity, child: seletor(true))],
          );
        }
        return Row(
          children: [
            Expanded(child: texto),
            const SizedBox(width: AppSpacing.md),
            seletor(false),
          ],
        );
      }),
    );
  }

  Widget _opcao(String chave, String titulo, String descricao) {
    final salvando = _salvando.contains(chave);
    return SwitchListTile(
      value: _valores[chave] ?? true,
      onChanged: salvando ? null : (v) => _alterar(chave, v),
      title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Padding(padding: const EdgeInsets.only(top: 2), child: Text(descricao)),
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
    );
  }
}

class _SecaoConfiguracao extends StatelessWidget {
  const _SecaoConfiguracao({required this.icon, required this.titulo, required this.opcoes});

  final IconData icon;
  final String titulo;
  final List<Widget> opcoes;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Material (e não DecoratedBox) para o efeito de toque dos SwitchListTile aparecer.
    return Material(
      color: cs.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        side: BorderSide(color: cs.outline.withValues(alpha: AppCardBorder.alpha), width: AppCardBorder.width),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, AppSpacing.xs),
              child: Row(
                children: [
                  Icon(icon, color: cs.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      titulo,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            for (final (i, o) in opcoes.indexed) ...[
              if (i > 0) Divider(height: 1, indent: AppSpacing.md, endIndent: AppSpacing.md, color: cs.outline.withValues(alpha: 0.2)),
              o,
            ],
          ],
        ),
      ),
    );
  }
}

/// Inclusão de uma cidade na área de entrega: nome da cidade + UF.
class _NovaCidadeDialog extends StatefulWidget {
  const _NovaCidadeDialog();

  @override
  State<_NovaCidadeDialog> createState() => _NovaCidadeDialogState();
}

class _NovaCidadeDialogState extends State<_NovaCidadeDialog> {
  final _cidade = TextEditingController();
  List<String> _ufs = const [];
  String? _uf;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregarUfs();
  }

  Future<void> _carregarUfs() async {
    try {
      final rows = await SupabaseService.select('uf', select: 'sigla', orderBy: 'sigla', limit: 100);
      if (!mounted) return;
      setState(() => _ufs = [for (final r in rows) (r['sigla'] ?? '').toString().trim().toUpperCase()].where((s) => s.isNotEmpty).toList());
    } catch (e) {
      debugPrint('NovaCidadeDialog: falha ao carregar UFs: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar as UFs.');
    }
  }

  @override
  void dispose() {
    _cidade.dispose();
    super.dispose();
  }

  void _confirmar() {
    final cidade = normalizeCollapsedSpaces(_cidade.text);
    if (cidade.isEmpty) return setState(() => _erro = 'Informe a cidade.');
    if (_uf == null) return setState(() => _erro = 'Selecione a UF.');
    Navigator.of(context).pop(CidadeAtendida(cidade: cidade, uf: _uf!));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Adicionar cidade'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Escreva o nome como aparece na busca do CEP (ex.: São Paulo). Acentos e maiúsculas não importam.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _cidade,
              autofocus: true,
              maxLength: 50,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) {
                if (_erro != null) setState(() => _erro = null);
              },
              decoration: const InputDecoration(labelText: 'Cidade *'),
            ),
            const SizedBox(height: AppSpacing.sm),
            SearchableSelectField<String>(
              options: [for (final uf in _ufs) SearchableOption<String>(value: uf, label: uf)],
              value: _uf,
              onChanged: (v) => setState(() {
                _uf = v;
                _erro = null;
              }),
              decoration: const InputDecoration(labelText: 'UF *'),
            ),
            if (_erro != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(_erro!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        FilledButton(onPressed: _confirmar, child: const Text('Adicionar')),
      ],
    );
  }
}

/// Aviso dentro da seção (sucesso ou erro), junto do controle que o gerou.
class _Aviso {
  const _Aviso(this.texto, {this.erro = false});

  final String texto;
  final bool erro;

  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cor = erro ? cs.error : cs.primary;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(erro ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded, size: 16, color: cor),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(texto, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cor, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}
