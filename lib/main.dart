import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const BelinhaApp());
}

class BelinhaApp extends StatelessWidget {
  const BelinhaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'B.E.L.I.N.H.A',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF060B14),
        primaryColor: const Color(0xFF00E5FF),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFF00B8D4),
          surface: Color(0xFF0D1626),
        ),
      ),
      home: const TelaPrincipalBelinha(),
    );
  }
}

class MensagemChat {
  final String autor;
  final String texto;
  final String? imagemBase64;
  final String? filtroVisual;
  final DateTime horario;

  MensagemChat({
    required this.autor,
    required this.texto,
    this.imagemBase64,
    this.filtroVisual,
    DateTime? horario,
  }) : horario = horario ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'autor': autor,
        'texto': texto,
        'imagemBase64': imagemBase64,
        'filtroVisual': filtroVisual,
        'horario': horario.toIso8601String(),
      };

  factory MensagemChat.fromJson(Map<String, dynamic> json) => MensagemChat(
        autor: json['autor'] ?? 'Belinha',
        texto: json['texto'] ?? '',
        imagemBase64: json['imagemBase64'],
        filtroVisual: json['filtroVisual'],
        horario: DateTime.tryParse(json['horario'] ?? '') ?? DateTime.now(),
      );
}

class SessaoConversa {
  final String id;
  String titulo;
  final List<MensagemChat> mensagens;

  SessaoConversa({
    required this.id,
    required this.titulo,
    required this.mensagens,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'titulo': titulo,
        'mensagens': mensagens.map((m) => m.toJson()).toList(),
      };

  factory SessaoConversa.fromJson(Map<String, dynamic> json) => SessaoConversa(
        id: json['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
        titulo: json['titulo'] ?? 'Nova Conversa',
        mensagens: (json['mensagens'] as List<dynamic>? ?? [])
            .map((e) => MensagemChat.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class TelaPrincipalBelinha extends StatefulWidget {
  const TelaPrincipalBelinha({super.key});

  @override
  State<TelaPrincipalBelinha> createState() => _TelaPrincipalBelinhaState();
}

class _TelaPrincipalBelinhaState extends State<TelaPrincipalBelinha> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _textoController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();
  final ImagePicker _picker = ImagePicker();

  String _urlServidor = 'https://belinha-cerebro.onrender.com';
  String _cidade = 'Taubaté';
  bool _vozAtiva = true;
  bool _escutaContinua = true;
  double _velocidadeVoz = 0.52;

  bool _carregando = false;
  bool _ouvindo = false;
  String _modoCamera = 'NORMAL';
  String? _imagemSelecionadaBase64;

  List<SessaoConversa> _historicoSessoes = [];
  late SessaoConversa _sessaoAtual;

  @override
  void initState() {
    super.initState();
    _sessaoAtual = SessaoConversa(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      titulo: 'Conversa ${_formatarHora(DateTime.now())}',
      mensagens: [],
    );
    _inicializarTudo();
  }

  String _formatarHora(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  Future<void> _inicializarTudo() async {
    await _carregarConfiguracoes();
    await _configurarVoz();
    await _iniciarNovaConversaLimpa(executarBriefing: true);
    if (_escutaContinua) {
      _iniciarEscutaVoz();
    }
  }

  Future<void> _carregarConfiguracoes() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _urlServidor = prefs.getString('url_servidor') ?? 'https://belinha-cerebro.onrender.com';
      _cidade = prefs.getString('cidade_belinha') ?? 'Taubaté';
      _vozAtiva = prefs.getBool('voz_ativa') ?? true;
      _escutaContinua = prefs.getBool('escuta_continua') ?? true;
      _velocidadeVoz = prefs.getDouble('velocidade_voz') ?? 0.52;

      final rawSessoes = prefs.getStringList('historico_sessoes') ?? [];
      _historicoSessoes = rawSessoes
          .map((s) => SessaoConversa.fromJson(jsonDecode(s)))
          .toList();
    });
  }

  Future<void> _salvarConfiguracoes() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('url_servidor', _urlServidor.trim().replaceAll(RegExp(r'/+$'), ''));
    await prefs.setString('cidade_belinha', _cidade.trim());
    await prefs.setBool('voz_ativa', _vozAtiva);
    await prefs.setBool('escuta_continua', _escutaContinua);
    await prefs.setDouble('velocidade_voz', _velocidadeVoz);
  }

  Future<void> _salvarHistoricoSessoes() async {
    final prefs = await SharedPreferences.getInstance();
    final idx = _historicoSessoes.indexWhere((s) => s.id == _sessaoAtual.id);
    if (_sessaoAtual.mensagens.isNotEmpty) {
      if (idx >= 0) {
        _historicoSessoes[idx] = _sessaoAtual;
      } else {
        _historicoSessoes.insert(0, _sessaoAtual);
      }
    }
    if (_historicoSessoes.length > 30) {
      _historicoSessoes = _historicoSessoes.sublist(0, 30);
    }
    await prefs.setStringList(
      'historico_sessoes',
      _historicoSessoes.map((s) => jsonEncode(s.toJson())).toList(),
    );
  }

  Future<void> _configurarVoz() async {
    await _tts.setLanguage('pt-BR');
    await _tts.setSpeechRate(_velocidadeVoz);
    await _tts.setPitch(1.05);
  }

  Future<void> _falar(String texto) async {
    if (!_vozAtiva || texto.trim().isEmpty) return;
    await _tts.stop();
    await _tts.setSpeechRate(_velocidadeVoz);
    await _tts.speak(texto);
  }

  Future<void> _iniciarNovaConversaLimpa({bool executarBriefing = false}) async {
    setState(() {
      _sessaoAtual = SessaoConversa(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        titulo: 'Sessão ${_formatarHora(DateTime.now())}',
        mensagens: [],
      );
      _imagemSelecionadaBase64 = null;
      _modoCamera = 'NORMAL';
    });
    if (executarBriefing) {
      await _solicitarBriefingAbertura(forcar: false);
    }
  }

  Future<void> _solicitarBriefingAbertura({bool forcar = false}) async {
    setState(() => _carregando = true);
    try {
      final baseUrl = _urlServidor.trim().replaceAll(RegExp(r'/+$'), '');
      final resp = await http
          .post(
            Uri.parse('$baseUrl/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mensagem': '__APP_ABERTO__',
              'cidade': _cidade,
            }),
          )
          .timeout(const Duration(seconds: 65));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        final texto = (data['resposta'] ?? '').toString();
        final hashNovo = (data['briefing_hash'] ?? '').toString();

        final prefs = await SharedPreferences.getInstance();
        final hashAnterior = prefs.getString('ultimo_briefing_hash') ?? '';

        if (forcar || (hashNovo.isNotEmpty && hashNovo != hashAnterior)) {
          await prefs.setString('ultimo_briefing_hash', hashNovo);
          _adicionarMensagem('Belinha', texto);
          await _falar(texto);
        } else {
          _adicionarMensagem('Belinha', 'Sistemas online, Senhor. Nenhuma manchete nova desde o último boletim. Aguardando comandos.');
        }
      } else {
        _adicionarMensagem('Belinha', 'Sistemas locais prontos, Senhor. Aguardando comandos.');
      }
    } catch (_) {
      _adicionarMensagem('Belinha', 'Sistemas locais ativos, Senhor. Pode enviar seu comando.');
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  void _adicionarMensagem(String autor, String texto, {String? imgB64, String? filtro}) {
    setState(() {
      _sessaoAtual.mensagens.add(
        MensagemChat(
          autor: autor,
          texto: texto,
          imagemBase64: imgB64,
          filtroVisual: filtro,
        ),
      );
      if (autor == 'Senhor' && _sessaoAtual.mensagens.length <= 2) {
        _sessaoAtual.titulo = texto.length > 26 ? '${texto.substring(0, 26)}...' : texto;
      }
    });
    _salvarHistoricoSessoes();
    Future.delayed(const Duration(milliseconds: 120), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _enviarMensagem([String? textoForcado]) async {
    final texto = (textoForcado ?? _textoController.text).trim();
    final imgParaEnviar = _imagemSelecionadaBase64;
    final modoAtual = _modoCamera;

    if (texto.isEmpty && imgParaEnviar == null) return;

    _textoController.clear();
    setState(() {
      _imagemSelecionadaBase64 = null;
      _carregando = true;
    });

    final labelUsuario = texto.isNotEmpty
        ? (imgParaEnviar != null ? '[$modoAtual] $texto' : texto)
        : '[$modoAtual] Imagem enviada para análise';

    _adicionarMensagem(
      'Senhor',
      labelUsuario,
      imgB64: imgParaEnviar,
      filtro: imgParaEnviar != null ? modoAtual : null,
    );

    try {
      final baseUrl = _urlServidor.trim().replaceAll(RegExp(r'/+$'), '');
      final resp = await http
          .post(
            Uri.parse('$baseUrl/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mensagem': texto,
              'imagem_base64': imgParaEnviar,
              'modo_camera': modoAtual,
              'cidade': _cidade,
            }),
          )
          .timeout(const Duration(seconds: 70));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        final respostaTexto = (data['resposta'] ?? 'Comando processado, Senhor.').toString();
        final imgGerada = data['imagem_gerada_base64']?.toString();
        final filtroFallback = data['filtro_fallback']?.toString();

        final imgFinal = (imgGerada != null && imgGerada.isNotEmpty)
            ? imgGerada
            : (filtroFallback != null ? imgParaEnviar : null);

        _adicionarMensagem(
          'Belinha',
          respostaTexto,
          imgB64: imgFinal,
          filtro: (imgGerada == null || imgGerada.isEmpty) ? filtroFallback : null,
        );
        await _falar(respostaTexto);
      } else {
        const aviso = 'Senhor, o servidor respondeu com instabilidade temporária. Tente novamente em instantes.';
        _adicionarMensagem('Belinha', aviso);
        await _falar(aviso);
      }
    } catch (_) {
      const aviso = 'Senhor, houve oscilação na conexão com o servidor. Verifique sua rede e tente novamente.';
      _adicionarMensagem('Belinha', aviso);
      await _falar(aviso);
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  Future<void> _capturarImagem(ImageSource origem) async {
    try {
      final XFile? foto = await _picker.pickImage(
        source: origem,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 85,
      );
      if (foto != null) {
        final bytes = await File(foto.path).readAsBytes();
        setState(() {
          _imagemSelecionadaBase64 = base64Encode(bytes);
        });
      }
    } catch (_) {}
  }

  Future<void> _iniciarEscutaVoz() async {
    try {
      final disponivel = await _speech.initialize(
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            if (mounted) setState(() => _ouvindo = false);
            if (_escutaContinua && mounted) {
              Future.delayed(const Duration(milliseconds: 600), _iniciarEscutaVoz);
            }
          }
        },
        onError: (_) {
          if (mounted) setState(() => _ouvindo = false);
        },
      );
      if (disponivel && mounted) {
        setState(() => _ouvindo = true);
        await _speech.listen(
          localeId: 'pt_BR',
          onResult: (res) {
            if (res.finalResult) {
              final falado = res.recognizedWords.trim();
              final low = falado.toLowerCase();
              if (low.contains('belinha')) {
                final limpo = falado.replaceAll(RegExp(r'(ei[,\s]*)?belinha[,\s]*', caseSensitive: false), '').trim();
                if (limpo.isNotEmpty) {
                  _enviarMensagem(limpo);
                } else {
                  _falar('Pois não, Senhor. Estou ouvindo.');
                }
              }
            }
          },
        );
      }
    } catch (_) {}
  }

  Widget _aplicarFiltroVisualWidget(Widget imagem, String? modo) {
    if (modo == 'RAIOX') {
      return ColorFiltered(
        colorFilter: const ColorFilter.matrix(<double>[
          0.1, 0.2, 0.4, 0, 0,
          0.2, 0.6, 0.9, 0, 20,
          0.5, 0.9, 1.4, 0, 65,
          0,   0,   0,   1, 0,
        ]),
        child: imagem,
      );
    }
    if (modo == 'TERMICO') {
      return ColorFiltered(
        colorFilter: const ColorFilter.matrix(<double>[
          1.45, 0.35, 0.0,  0, 28,
          0.35, 0.85, 0.0,  0, 10,
          0.0,  0.10, 0.35, 0, 0,
          0,    0,    0,    1, 0,
        ]),
        child: imagem,
      );
    }
    return imagem;
  }

  void _abrirConfiguracoes() {
    final urlCtrl = TextEditingController(text: _urlServidor);
    final cidCtrl = TextEditingController(text: _cidade);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0D1626),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'CONFIGURAÇÕES B.E.L.I.N.H.A',
                  style: TextStyle(color: Color(0xFF00E5FF), fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 1.2),
                ),
                const SizedBox(height: 16),
                SwitchListTile(
                  title: const Text('Resposta por Voz (Áudio)'),
                  value: _vozAtiva,
                  activeColor: const Color(0xFF00E5FF),
                  onChanged: (v) {
                    setState(() => _vozAtiva = v);
                    setModalState(() => _vozAtiva = v);
                    _salvarConfiguracoes();
                  },
                ),
                SwitchListTile(
                  title: const Text('Ativação por Voz ("Ei, Belinha")'),
                  value: _escutaContinua,
                  activeColor: const Color(0xFF00E5FF),
                  onChanged: (v) {
                    setState(() => _escutaContinua = v);
                    setModalState(() => _escutaContinua = v);
                    _salvarConfiguracoes();
                    if (v) {
                      _iniciarEscutaVoz();
                    } else {
                      _speech.stop();
                    }
                  },
                ),
                const SizedBox(height: 8),
                Text('Velocidade da Voz: ${_velocidadeVoz.toStringAsFixed(2)}'),
                Slider(
                  value: _velocidadeVoz,
                  min: 0.3,
                  max: 0.9,
                  activeColor: const Color(0xFF00E5FF),
                  onChanged: (v) {
                    setState(() => _velocidadeVoz = v);
                    setModalState(() => _velocidadeVoz = v);
                    _salvarConfiguracoes();
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: cidCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Cidade (Clima e Notícias)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'URL do Servidor Render',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00E5FF),
                      foregroundColor: Colors.black,
                    ),
                    onPressed: () {
                      setState(() {
                        _cidade = cidCtrl.text.trim().isEmpty ? 'Taubaté' : cidCtrl.text.trim();
                        _urlServidor = urlCtrl.text.trim().isEmpty ? 'https://belinha-cerebro.onrender.com' : urlCtrl.text.trim();
                      });
                      _salvarConfiguracoes();
                      Navigator.pop(ctx);
                    },
                    child: const Text('SALVAR CONFIGURAÇÕES', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      drawer: Drawer(
        backgroundColor: const Color(0xFF0A1220),
        child: SafeArea(
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'CONVERSAS ANTERIORES',
                  style: TextStyle(color: Color(0xFF00E5FF), fontWeight: FontWeight.bold, letterSpacing: 1.1),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.add, color: Color(0xFF00E5FF)),
                    label: const Text('Nova Conversa', style: TextStyle(color: Color(0xFF00E5FF))),
                    onPressed: () {
                      Navigator.pop(context);
                      _iniciarNovaConversaLimpa(executarBriefing: false);
                    },
                  ),
                ),
              ),
              const Divider(),
              Expanded(
                child: ListView.builder(
                  itemCount: _historicoSessoes.length,
                  itemBuilder: (ctx, i) {
                    final s = _historicoSessoes[i];
                    return ListTile(
                      leading: const Icon(Icons.chat_bubble_outline, color: Color(0xFF00E5FF), size: 18),
                      title: Text(s.titulo, maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () {
                        setState(() => _sessaoAtual = s);
                        Navigator.pop(context);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A1220),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.menu, color: Color(0xFF00E5FF)),
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        ),
        title: Row(
          children: [
            const Text('B.E.L.I.N.H.A', style: TextStyle(color: Color(0xFF00E5FF), fontWeight: FontWeight.bold, letterSpacing: 1.5)),
            const SizedBox(width: 8),
            Icon(
              _ouvindo ? Icons.mic : Icons.mic_none,
              size: 16,
              color: _ouvindo ? Colors.greenAccent : Colors.white38,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Atualizar Clima e Notícias',
            icon: const Icon(Icons.refresh, color: Color(0xFF00E5FF)),
            onPressed: () => _solicitarBriefingAbertura(forcar: true),
          ),
          IconButton(
            tooltip: 'Configurações',
            icon: const Icon(Icons.settings, color: Color(0xFF00E5FF)),
            onPressed: _abrirConfiguracoes,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(14),
              itemCount: _sessaoAtual.mensagens.length,
              itemBuilder: (ctx, idx) {
                final m = _sessaoAtual.mensagens[idx];
                final isUser = m.autor == 'Senhor';
                return Align(
                  alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    padding: const EdgeInsets.all(12),
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
                    decoration: BoxDecoration(
                      color: isUser ? const Color(0xFF0E2A47) : const Color(0xFF101C30),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isUser ? const Color(0xFF00E5FF).withOpacity(0.45) : Colors.white12,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.autor,
                          style: TextStyle(
                            color: isUser ? const Color(0xFF00E5FF) : Colors.cyanAccent,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (m.imagemBase64 != null && m.imagemBase64!.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: _aplicarFiltroVisualWidget(
                              Image.memory(
                                base64Decode(m.imagemBase64!),
                                fit: BoxFit.cover,
                              ),
                              m.filtroVisual,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(m.texto, style: const TextStyle(fontSize: 14.5, height: 1.35)),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (_carregando)
            const LinearProgressIndicator(
              color: Color(0xFF00E5FF),
              backgroundColor: Color(0xFF0A1220),
            ),
          if (_imagemSelecionadaBase64 != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: const Color(0xFF0D1626),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 64,
                      height: 64,
                      child: _aplicarFiltroVisualWidget(
                        Image.memory(base64Decode(_imagemSelecionadaBase64!), fit: BoxFit.cover),
                        _modoCamera,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Modo selecionado: $_modoCamera',
                      style: const TextStyle(color: Color(0xFF00E5FF), fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: () => setState(() => _imagemSelecionadaBase64 = null),
                  ),
                ],
              ),
            ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: ['NORMAL', 'TÉRMICO', 'RAIO-X', 'MEDIR', 'ESPECULAR'].map((modo) {
                final chaveModo = modo == 'TÉRMICO' ? 'TERMICO' : (modo == 'RAIO-X' ? 'RAIOX' : modo);
                final ativo = _modoCamera == chaveModo;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(modo, style: TextStyle(fontSize: 11, color: ativo ? Colors.black : Colors.white)),
                    selected: ativo,
                    selectedColor: const Color(0xFF00E5FF),
                    backgroundColor: const Color(0xFF101C30),
                    onSelected: (_) => setState(() => _modoCamera = chaveModo),
                  ),
                );
              }).toList(),
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              color: const Color(0xFF0A1220),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                    onPressed: () => _capturarImagem(ImageSource.camera),
                  ),
                  IconButton(
                    icon: const Icon(Icons.photo_library, color: Color(0xFF00E5FF)),
                    onPressed: () => _capturarImagem(ImageSource.gallery),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _textoController,
                      onSubmitted: (_) => _enviarMensagem(),
                      decoration: const InputDecoration(
                        hintText: 'Comando para B.E.L.I.N.H.A...',
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.send, color: Color(0xFF00E5FF)),
                    onPressed: () => _enviarMensagem(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
