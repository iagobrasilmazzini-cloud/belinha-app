import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:permission_handler/permission_handler.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
          secondary: Color(0xFF00B0FF),
          surface: Color(0xFF0D1726),
        ),
      ),
      home: const TelaPrincipalBelinha(),
    );
  }
}

class MensagemChat {
  final String texto;
  final bool isUsuario;
  final String? imagemBase64;
  final String? imagemGeradaBase64;
  final String? modoLente;
  final DateTime horario;

  MensagemChat({
    required this.texto,
    required this.isUsuario,
    this.imagemBase64,
    this.imagemGeradaBase64,
    this.modoLente,
    DateTime? horario,
  }) : horario = horario ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'texto': texto,
        'isUsuario': isUsuario,
        'imagemBase64': imagemBase64,
        'imagemGeradaBase64': imagemGeradaBase64,
        'modoLente': modoLente,
        'horario': horario.toIso8601String(),
      };

  factory MensagemChat.fromJson(Map<String, dynamic> json) => MensagemChat(
        texto: json['texto'] ?? '',
        isUsuario: json['isUsuario'] ?? false,
        imagemBase64: json['imagemBase64'],
        imagemGeradaBase64: json['imagemGeradaBase64'],
        modoLente: json['modoLente'],
        horario: DateTime.tryParse(json['horario'] ?? '') ?? DateTime.now(),
      );
}

class SessaoConversa {
  final String id;
  String titulo;
  final DateTime criadaEm;
  List<MensagemChat> mensagens;

  SessaoConversa({
    required this.id,
    required this.titulo,
    required this.criadaEm,
    required this.mensagens,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'titulo': titulo,
        'criadaEm': criadaEm.toIso8601String(),
        'mensagens': mensagens.map((m) => m.toJson()).toList(),
      };

  factory SessaoConversa.fromJson(Map<String, dynamic> json) => SessaoConversa(
        id: json['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
        titulo: json['titulo'] ?? 'Nova Conversa',
        criadaEm: DateTime.tryParse(json['criadaEm'] ?? '') ?? DateTime.now(),
        mensagens: (json['mensagens'] as List<dynamic>? ?? [])
            .map((e) => MensagemChat.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class TelaPrincipalBelinha extends StatefulWidget {
  const TelaPrincipalBelinha({super.key});

  @override
  State<TelaPrincipalBelinha> createState() => _TelaPrincipalBelinhaState();
}

class _TelaPrincipalBelinhaState extends State<TelaPrincipalBelinha>
    with WidgetsBindingObserver {
  final TextEditingController _textoController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();
  final ImagePicker _picker = ImagePicker();

  String _urlServidor = 'https://belinha-cerebro.onrender.com/chat';
  String _cidadePadrao = 'Taubaté';
  double _velocidadeVoz = 0.52;
  bool _vozAtiva = true;
  bool _escutaContinuaAtiva = true;
  bool _carregando = false;
  bool _ouvindoAtivamente = false;
  bool _falandoAtualmente = false;

  String _modoCamera = 'NORMAL';
  File? _imagemSelecionada;
  String? _imagemSelecionadaBase64;

  List<SessaoConversa> _sessoes = [];
  late SessaoConversa _sessaoAtual;
  String _ultimoBriefingHash = '';
  bool _inicializado = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sessaoAtual = SessaoConversa(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      titulo: 'Nova Sessão',
      criadaEm: DateTime.now(),
      mensagens: [],
    );
    _inicializarSistema();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tts.stop();
    _speech.stop();
    _textoController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _escutaContinuaAtiva) {
      _iniciarEscutaContinua();
    }
  }

  Future<void> _inicializarSistema() async {
    await _pedirPermissoes();
    await _carregarPreferencias();
    await _configurarVoz();
    await _iniciarSpeech();

    if (mounted) {
      setState(() {
        _sessoes.insert(0, _sessaoAtual);
        _inicializado = true;
      });
    }

    await _buscarBriefingInicial(forcarFala: false);

    if (_escutaContinuaAtiva) {
      _iniciarEscutaContinua();
    }
  }

  Future<void> _pedirPermissoes() async {
    await [
      Permission.microphone,
      Permission.camera,
      Permission.speech,
    ].request();
  }

  Future<void> _carregarPreferencias() async {
    final prefs = await SharedPreferences.getInstance();
    _urlServidor =
        prefs.getString('url_servidor') ?? 'https://belinha-cerebro.onrender.com/chat';
    _cidadePadrao = prefs.getString('cidade_padrao') ?? 'Taubaté';
    _velocidadeVoz = prefs.getDouble('velocidade_voz') ?? 0.52;
    _vozAtiva = prefs.getBool('voz_ativa') ?? true;
    _escutaContinuaAtiva = prefs.getBool('escuta_continua') ?? true;
    _ultimoBriefingHash = prefs.getString('ultimo_briefing_hash') ?? '';

    final rawSessoes = prefs.getString('sessoes_belinha');
    if (rawSessoes != null && rawSessoes.isNotEmpty) {
      try {
        final List<dynamic> decoded = jsonDecode(rawSessoes);
        _sessoes = decoded
            .map((e) => SessaoConversa.fromJson(e as Map<String, dynamic>))
            .where((s) => s.mensagens.isNotEmpty)
            .toList();
      } catch (_) {}
    }
  }

  Future<void> _salvarPreferencias() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('url_servidor', _urlServidor);
    await prefs.setString('cidade_padrao', _cidadePadrao);
    await prefs.setDouble('velocidade_voz', _velocidadeVoz);
    await prefs.setBool('voz_ativa', _vozAtiva);
    await prefs.setBool('escuta_continua', _escutaContinuaAtiva);
    await prefs.setString('ultimo_briefing_hash', _ultimoBriefingHash);

    final validas = _sessoes.where((s) => s.mensagens.isNotEmpty).take(30).toList();
    await prefs.setString(
      'sessoes_belinha',
      jsonEncode(validas.map((s) => s.toJson()).toList()),
    );
  }

  Future<void> _configurarVoz() async {
    await _tts.setLanguage('pt-BR');
    await _tts.setSpeechRate(_velocidadeVoz);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.02);

    _tts.setStartHandler(() {
      if (mounted) {
        setState(() => _falandoAtualmente = true);
      }
    });

    _tts.setCompletionHandler(() {
      if (mounted) {
        setState(() => _falandoAtualmente = false);
      }
      if (_escutaContinuaAtiva) {
        _iniciarEscutaContinua();
      }
    });

    _tts.setCancelHandler(() {
      if (mounted) {
        setState(() => _falandoAtualmente = false);
      }
    });
  }

  Future<void> _falar(String texto) async {
    if (!_vozAtiva || texto.trim().isEmpty) return;
    final limpo = texto
        .replaceAll(RegExp(r'[*#_`>]'), '')
        .replaceAll(RegExp(r'https?://\S+'), '')
        .trim();
    if (limpo.isEmpty) return;

    try {
      await _speech.stop();
    } catch (_) {}

    await _tts.setSpeechRate(_velocidadeVoz);
    await _tts.speak(limpo);
  }

  Future<void> _iniciarSpeech() async {
    try {
      await _speech.initialize(
        onStatus: (status) {
          if ((status == 'done' || status == 'notListening') &&
              _escutaContinuaAtiva &&
              !_falandoAtualmente &&
              !_carregando) {
            Future.delayed(const Duration(milliseconds: 500), () {
              if (mounted && _escutaContinuaAtiva && !_falandoAtualmente) {
                _iniciarEscutaContinua();
              }
            });
          }
        },
        onError: (_) {
          if (_escutaContinuaAtiva && !_falandoAtualmente) {
            Future.delayed(const Duration(seconds: 1), () {
              if (mounted && _escutaContinuaAtiva && !_falandoAtualmente) {
                _iniciarEscutaContinua();
              }
            });
          }
        },
      );
    } catch (_) {}
  }

  Future<void> _iniciarEscutaContinua() async {
    if (!_escutaContinuaAtiva || _falandoAtualmente || _carregando) return;
    if (!_speech.isAvailable) {
      await _iniciarSpeech();
    }
    if (_speech.isListening) return;

    try {
      await _speech.listen(
        localeId: 'pt_BR',
        listenMode: stt.ListenMode.dictation,
        partialResults: true,
        onResult: (result) {
          final fala = result.recognizedWords.trim();
          if (fala.isEmpty) return;

          final lower = fala.toLowerCase();
          final ativou = lower.contains('belinha') ||
              lower.contains('ei belinha') ||
              lower.contains('oi belinha');

          if (ativou && !_ouvindoAtivamente) {
            if (mounted) {
              setState(() => _ouvindoAtivamente = true);
            }
          }

          if (result.finalResult) {
            String comando = fala;
            final regexPrefixo = RegExp(
              r'^(ei|oi|olá|ola)?[,\s]*belinha[,\s]*',
              caseSensitive: false,
            );
            if (regexPrefixo.hasMatch(comando)) {
              comando = comando.replaceFirst(regexPrefixo, '').trim();
              if (comando.isEmpty) {
                if (mounted) {
                  setState(() => _ouvindoAtivamente = false);
                }
                _falar('Pois não, Senhor. Estou ouvindo.');
                return;
              }
              if (mounted) {
                setState(() => _ouvindoAtivamente = false);
              }
              _enviarMensagem(textoCustomizado: comando);
            } else if (_ouvindoAtivamente) {
              if (mounted) {
                setState(() => _ouvindoAtivamente = false);
              }
              _enviarMensagem(textoCustomizado: comando);
            }
          }
        },
      );
    } catch (_) {}
  }

  void _rolarParaFinal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _buscarBriefingInicial({bool forcarFala = false}) async {
    if (_carregando) return;
    setState(() => _carregando = true);

    try {
      final resp = await http
          .post(
            Uri.parse(_urlServidor),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mensagem': '__APP_ABERTO__',
              'cidade': _cidadePadrao,
              'sessao_id': _sessaoAtual.id,
            }),
          )
          .timeout(const Duration(seconds: 65));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        final respostaTexto = (data['resposta'] ?? '').toString().trim();
        final hashNoticia =
            (data['briefing_hash'] ?? respostaTexto.hashCode.toString()).toString();

        if (respostaTexto.isNotEmpty) {
          final mudou = forcarFala || (hashNoticia != _ultimoBriefingHash);
          if (mudou) {
            _ultimoBriefingHash = hashNoticia;
            await _salvarPreferencias();
            if (mounted) {
              setState(() {
                _sessaoAtual.mensagens.add(
                  MensagemChat(texto: respostaTexto, isUsuario: false),
                );
              });
              _rolarParaFinal();
            }
            await _falar(respostaTexto);
          } else {
            const saudacaoCurta =
                'Bem-vindo de volta, Senhor. Estou pronta para os seus comandos.';
            if (mounted) {
              setState(() {
                _sessaoAtual.mensagens.add(
                  MensagemChat(texto: saudacaoCurta, isUsuario: false),
                );
              });
              _rolarParaFinal();
            }
          }
        }
      }
    } catch (_) {
      if (mounted && _sessaoAtual.mensagens.isEmpty) {
        setState(() {
          _sessaoAtual.mensagens.add(
            MensagemChat(
              texto: 'Sistemas online, Senhor. Como posso ajudá-lo hoje?',
              isUsuario: false,
            ),
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() => _carregando = false);
      }
    }
  }

  Future<void> _selecionarImagem(ImageSource origem) async {
    try {
      final XFile? foto = await _picker.pickImage(
        source: origem,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 85,
      );
      if (foto == null) return;

      final bytes = await foto.readAsBytes();
      final b64 = base64Encode(bytes);

      if (mounted) {
        setState(() {
          _imagemSelecionada = File(foto.path);
          _imagemSelecionadaBase64 = b64;
        });
      }
    } catch (_) {}
  }

  ColorFilter? _obterFiltroPreview(String modo) {
    if (modo == 'RAIO-X' || modo == 'RAIOX') {
      return const ColorFilter.matrix(<double>[
        -0.35, -0.35, -0.35, 0, 210,
        -0.10, -0.10, -0.10, 0, 240,
        0.10,  0.10,  0.10,  0, 255,
        0,     0,     0,     1, 0,
      ]);
    }
    if (modo == 'TÉRMICO' || modo == 'TERMICO') {
      return const ColorFilter.matrix(<double>[
        1.55, 0.35, 0.0,  0, 25,
        0.25, 0.75, 0.0,  0, 10,
        0.0,  0.10, 0.35, 0, 0,
        0,    0,    0,    1, 0,
      ]);
    }
    return null;
  }

  Future<void> _enviarMensagem({String? textoCustomizado}) async {
    final texto = (textoCustomizado ?? _textoController.text).trim();
    final b64Envio = _imagemSelecionadaBase64;
    final modoEnvio = _modoCamera;

    if (texto.isEmpty && b64Envio == null) return;
    if (_carregando) return;

    final textoExibicao = texto.isNotEmpty
        ? texto
        : (modoEnvio == 'RAIO-X'
            ? 'Analisar imagem em modo Raio-X'
            : modoEnvio == 'TÉRMICO'
                ? 'Analisar imagem em modo Visão Térmica'
                : modoEnvio == 'MEDIR'
                    ? 'Medir dimensões na imagem'
                    : modoEnvio == 'ESPECULAR'
                        ? 'Realizar projeção espacial na imagem'
                        : 'Analisar esta imagem');

    setState(() {
      _carregando = true;
      _textoController.clear();
      _imagemSelecionada = null;
      _imagemSelecionadaBase64 = null;

      if (_sessaoAtual.mensagens.isEmpty) {
        _sessaoAtual.titulo = textoExibicao.length > 28
            ? '${textoExibicao.substring(0, 28)}...'
            : textoExibicao;
      }

      _sessaoAtual.mensagens.add(
        MensagemChat(
          texto: textoExibicao,
          isUsuario: true,
          imagemBase64: b64Envio,
          modoLente: b64Envio != null ? modoEnvio : null,
        ),
      );
    });

    _rolarParaFinal();
    await _salvarPreferencias();

    try {
      final resp = await http
          .post(
            Uri.parse(_urlServidor),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mensagem': textoExibicao,
              'imagem_base64': b64Envio,
              'modo_visao': modoEnvio,
              'cidade': _cidadePadrao,
              'sessao_id': _sessaoAtual.id,
            }),
          )
          .timeout(const Duration(seconds: 75));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        final respostaTexto = (data['resposta'] ??
                'Análise concluída com sucesso, Senhor.')
            .toString();

        final String? imgRetorno = (data['imagem_gerada'] ??
                data['imagem_base64'] ??
                data['imagem'] ??
                data['image_base64'])
            ?.toString();

        if (mounted) {
          setState(() {
            _sessaoAtual.mensagens.add(
              MensagemChat(
                texto: respostaTexto,
                isUsuario: false,
                imagemGeradaBase64:
                    (imgRetorno != null && imgRetorno.isNotEmpty) ? imgRetorno : null,
                modoLente: modoEnvio,
              ),
            );
          });
          _rolarParaFinal();
        }
        await _salvarPreferencias();
        await _falar(respostaTexto);
      } else {
        throw Exception('HTTP ${resp.statusCode}');
      }
    } catch (_) {
      const msgErro =
          'Senhor, houve uma breve instabilidade na conexão com o servidor. Por favor, tente enviar novamente.';
      if (mounted) {
        setState(() {
          _sessaoAtual.mensagens.add(
            MensagemChat(texto: msgErro, isUsuario: false),
          );
        });
        _rolarParaFinal();
      }
      await _falar(msgErro);
    } finally {
      if (mounted) {
        setState(() => _carregando = false);
      }
    }
  }

  void _criarNovaConversa() {
    final nova = SessaoConversa(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      titulo: 'Nova Sessão',
      criadaEm: DateTime.now(),
      mensagens: [],
    );
    setState(() {
      _sessaoAtual = nova;
      _sessoes.insert(0, nova);
      _imagemSelecionada = null;
      _imagemSelecionadaBase64 = null;
    });
    Navigator.of(context).pop();
  }

  void _abrirConfiguracoes() {
    final urlCtrl = TextEditingController(text: _urlServidor);
    final cidadeCtrl = TextEditingController(text: _cidadePadrao);
    double velTemp = _velocidadeVoz;
    bool escutaTemp = _escutaContinuaAtiva;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0D1726),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Padding(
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
                      'Configurações da B.E.L.I.N.H.A',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF00E5FF),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: cidadeCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Cidade para Clima',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: urlCtrl,
                      decoration: const InputDecoration(
                        labelText: 'URL do Servidor (Render)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text('Velocidade da Voz: ${velTemp.toStringAsFixed(2)}'),
                    Slider(
                      value: velTemp,
                      min: 0.30,
                      max: 0.85,
                      activeColor: const Color(0xFF00E5FF),
                      onChanged: (v) => setModalState(() => velTemp = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Ativação por Voz ("Ei, Belinha")'),
                      value: escutaTemp,
                      activeColor: const Color(0xFF00E5FF),
                      onChanged: (v) => setModalState(() => escutaTemp = v),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00E5FF),
                          foregroundColor: Colors.black,
                        ),
                        onPressed: () async {
                          setState(() {
                            _cidadePadrao = cidadeCtrl.text.trim().isEmpty
                                ? 'Taubaté'
                                : cidadeCtrl.text.trim();
                            _urlServidor = urlCtrl.text.trim().isEmpty
                                ? 'https://belinha-cerebro.onrender.com/chat'
                                : urlCtrl.text.trim();
                            _velocidadeVoz = velTemp;
                            _escutaContinuaAtiva = escutaTemp;
                          });
                          await _salvarPreferencias();
                          if (_escutaContinuaAtiva) {
                            _iniciarEscutaContinua();
                          } else {
                            await _speech.stop();
                          }
                          if (mounted) Navigator.pop(ctx);
                        },
                        child: const Text(
                          'Salvar Configurações',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _construirImagemBase64(String b64, {ColorFilter? filtro}) {
    try {
      final limpo = b64.contains(',') ? b64.split(',').last : b64;
      final bytes = base64Decode(limpo);
      Widget img = ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          width: double.infinity,
        ),
      );
      if (filtro != null) {
        img = ColorFiltered(colorFilter: filtro, child: img);
      }
      return img;
    } catch (_) {
      return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final modos = ['NORMAL', 'TÉRMICO', 'RAIO-X', 'MEDIR', 'ESPECULAR'];

    return Scaffold(
      drawer: Drawer(
        backgroundColor: const Color(0xFF0A1220),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00E5FF),
                      foregroundColor: Colors.black,
                    ),
                    onPressed: _criarNovaConversa,
                    icon: const Icon(Icons.add),
                    label: const Text(
                      'Nova Conversa',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ),
              const Divider(color: Colors.white12),
              Expanded(
                child: ListView.builder(
                  itemCount: _sessoes.length,
                  itemBuilder: (ctx, i) {
                    final s = _sessoes[i];
                    final selecionada = s.id == _sessaoAtual.id;
                    return ListTile(
                      selected: selecionada,
                      selectedTileColor: const Color(0xFF00E5FF).withOpacity(0.12),
                      leading: const Icon(
                        Icons.chat_bubble_outline,
                        color: Color(0xFF00E5FF),
                        size: 20,
                      ),
                      title: Text(
                        s.titulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () {
                        setState(() => _sessaoAtual = s);
                        Navigator.pop(ctx);
                      },
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () async {
                          setState(() {
                            _sessoes.removeWhere((item) => item.id == s.id);
                            if (_sessoes.isEmpty) {
                              _sessaoAtual = SessaoConversa(
                                id: DateTime.now()
                                    .millisecondsSinceEpoch
                                    .toString(),
                                titulo: 'Nova Sessão',
                                criadaEm: DateTime.now(),
                                mensagens: [],
                              );
                              _sessoes.add(_sessaoAtual);
                            } else if (selecionada) {
                              _sessaoAtual = _sessoes.first;
                            }
                          });
                          await _salvarPreferencias();
                        },
                      ),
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
        title: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _ouvindoAtivamente
                    ? Colors.greenAccent
                    : const Color(0xFF00E5FF),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF00E5FF).withOpacity(0.7),
                    blurRadius: 8,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'B.E.L.I.N.H.A',
              style: TextStyle(
                letterSpacing: 2,
                fontWeight: FontWeight.bold,
                color: Color(0xFF00E5FF),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Atualizar Clima e Notícias',
            icon: const Icon(Icons.refresh, color: Color(0xFF00E5FF)),
            onPressed: () => _buscarBriefingInicial(forcarFala: true),
          ),
          IconButton(
            tooltip: _vozAtiva ? 'Silenciar Voz' : 'Ativar Voz',
            icon: Icon(
              _vozAtiva ? Icons.volume_up : Icons.volume_off,
              color: _vozAtiva ? const Color(0xFF00E5FF) : Colors.grey,
            ),
            onPressed: () async {
              setState(() => _vozAtiva = !_vozAtiva);
              if (!_vozAtiva) await _tts.stop();
              await _salvarPreferencias();
            },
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
          SizedBox(
            height: 44,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              scrollDirection: Axis.horizontal,
              itemCount: modos.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final m = modos[i];
                final ativo = _modoCamera == m;
                return ChoiceChip(
                  label: Text(
                    m,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: ativo ? Colors.black : Colors.white70,
                    ),
                  ),
                  selected: ativo,
                  selectedColor: const Color(0xFF00E5FF),
                  backgroundColor: const Color(0xFF101C30),
                  onSelected: (_) => setState(() => _modoCamera = m),
                );
              },
            ),
          ),
          Expanded(
            child: !_inicializado
                ? const Center(
                    child: CircularProgressIndicator(color: Color(0xFF00E5FF)),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(14),
                    itemCount: _sessaoAtual.mensagens.length,
                    itemBuilder: (ctx, idx) {
                      final msg = _sessaoAtual.mensagens[idx];
                      return Align(
                        alignment: msg.isUsuario
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 6),
                          padding: const EdgeInsets.all(12),
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.84,
                          ),
                          decoration: BoxDecoration(
                            color: msg.isUsuario
                                ? const Color(0xFF005B7F)
                                : const Color(0xFF0F1B2E),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: msg.isUsuario
                                  ? const Color(0xFF00E5FF).withOpacity(0.5)
                                  : Colors.white12,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (msg.imagemBase64 != null) ...[
                                _construirImagemBase64(msg.imagemBase64!),
                                const SizedBox(height: 8),
                              ],
                              Text(
                                msg.texto,
                                style: const TextStyle(
                                  fontSize: 15,
                                  height: 1.4,
                                  color: Colors.white,
                                ),
                              ),
                              if (msg.imagemGeradaBase64 != null) ...[
                                const SizedBox(height: 10),
                                _construirImagemBase64(msg.imagemGeradaBase64!),
                              ],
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
              backgroundColor: Color(0xFF0D1726),
            ),
          if (_imagemSelecionada != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: const Color(0xFF0D1726),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 64,
                      height: 64,
                      child: _obterFiltroPreview(_modoCamera) != null
                          ? ColorFiltered(
                              colorFilter: _obterFiltroPreview(_modoCamera)!,
                              child: Image.file(
                                _imagemSelecionada!,
                                fit: BoxFit.cover,
                              ),
                            )
                          : Image.file(
                              _imagemSelecionada!,
                              fit: BoxFit.cover,
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Modo ativo: $_modoCamera',
                      style: const TextStyle(
                        color: Color(0xFF00E5FF),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: () {
                      setState(() {
                        _imagemSelecionada = null;
                        _imagemSelecionadaBase64 = null;
                      });
                    },
                  ),
                ],
              ),
            ),
          SafeArea(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              color: const Color(0xFF0A1220),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                    onPressed: () => _selecionarImagem(ImageSource.camera),
                  ),
                  IconButton(
                    icon: const Icon(Icons.photo_library, color: Color(0xFF00E5FF)),
                    onPressed: () => _selecionarImagem(ImageSource.gallery),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _textoController,
                      onSubmitted: (_) => _enviarMensagem(),
                      decoration: const InputDecoration(
                        hintText: 'Fale ou digite para a B.E.L.I.N.H.A...',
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
