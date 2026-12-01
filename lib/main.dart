import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

const String backendUrl = 'https://belinha-cerebro.onrender.com/conversar';

@pragma('vm:entry-point')
void startCallback() {
  FlutterForegroundTask.setTaskHandler(BelinhaTaskHandler());
}

class BelinhaTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp) async {}
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();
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
        scaffoldBackgroundColor: const Color(0xFF040B14),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFF00FF88),
        ),
      ),
      home: const WithForegroundTask(child: BelinhaHomePage()),
    );
  }
}

class MensagemChat {
  final String remetente; // 'usuario' ou 'belinha'
  final String texto;
  final String? imagemBase64;
  final String modo;
  final DateTime horario;

  MensagemChat({
    required this.remetente,
    required this.texto,
    this.imagemBase64,
    this.modo = 'normal',
    DateTime? horario,
  }) : horario = horario ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'remetente': remetente,
        'texto': texto,
        'imagemBase64': imagemBase64,
        'modo': modo,
        'horario': horario.toIso8601String(),
      };

  factory MensagemChat.fromJson(Map<String, dynamic> json) => MensagemChat(
        remetente: json['remetente'] ?? 'belinha',
        texto: json['texto'] ?? '',
        imagemBase64: json['imagemBase64'],
        modo: json['modo'] ?? 'normal',
        horario: DateTime.tryParse(json['horario'] ?? '') ?? DateTime.now(),
      );
}

class SessaoConversa {
  final String id;
  String titulo;
  final DateTime criadaEm;
  final List<MensagemChat> mensagens;

  SessaoConversa({
    required this.id,
    required this.titulo,
    DateTime? criadaEm,
    List<MensagemChat>? mensagens,
  })  : criadaEm = criadaEm ?? DateTime.now(),
        mensagens = mensagens ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'titulo': titulo,
        'criadaEm': criadaEm.toIso8601String(),
        'mensagens': mensagens.map((m) => m.toJson()).toList(),
      };

  factory SessaoConversa.fromJson(Map<String, dynamic> json) => SessaoConversa(
        id: json['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
        titulo: json['titulo'] ?? 'Nova Sessão',
        criadaEm: DateTime.tryParse(json['criadaEm'] ?? '') ?? DateTime.now(),
        mensagens: (json['mensagens'] as List<dynamic>? ?? [])
            .map((e) => MensagemChat.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class BelinhaHomePage extends StatefulWidget {
  const BelinhaHomePage({super.key});

  @override
  State<BelinhaHomePage> createState() => _BelinhaHomePageState();
}

class _BelinhaHomePageState extends State<BelinhaHomePage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();

  late AnimationController _pulseController;
  Timer? _vigiliaTimer;

  bool _speechDisponivel = false;
  bool _ouvindoComando = false;
  bool _ouvindoVigilia = false;
  bool _processando = false;
  bool _falando = false;

  // Configurações centralizadas na aba de Configurações
  bool _falaAtiva = true;
  bool _wakeWordAtiva = true;
  bool _segundoPlanoAtivo = false;
  double _velocidadeVoz = 0.52;

  // Modos de Câmera / Visão (ficam junto da conversa)
  String _modoCamera = 'normal'; // normal, termico, raiox, medicao, especulacao
  String? _imagemPendenteBase64;

  String _statusTexto = 'INICIALIZANDO SISTEMAS...';
  String _transcricaoParcial = '';

  // Histórico de sessões e mensagens
  List<SessaoConversa> _sessoes = [];
  int _indiceSessaoAtual = 0;

  SessaoConversa get _sessaoAtual => _sessoes[_indiceSessaoAtual];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _sessoes = [
      SessaoConversa(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        titulo: 'Sessão Principal',
      ),
    ];

    _inicializarTudo();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _vigiliaTimer?.cancel();
    _pulseController.dispose();
    _textController.dispose();
    _scrollController.dispose();
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _wakeWordAtiva &&
        !_ouvindoComando &&
        !_processando &&
        !_falando) {
      _iniciarVigilia();
    }
  }

  Future<File> _arquivoHistorico() async {
    final dir = Directory.systemTemp;
    return File('${dir.path}/belinha_sessoes_v14.json');
  }

  Future<void> _carregarHistoricoLocal() async {
    try {
      final arq = await _arquivoHistorico();
      if (await arq.exists()) {
        final raw = await arq.readAsString();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        final lista = (decoded['sessoes'] as List<dynamic>? ?? [])
            .map((e) => SessaoConversa.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        if (lista.isNotEmpty) {
          setState(() {
            _sessoes = lista;
            _indiceSessaoAtual = 0;
            _falaAtiva = decoded['falaAtiva'] ?? true;
            _wakeWordAtiva = decoded['wakeWordAtiva'] ?? true;
            _velocidadeVoz = (decoded['velocidadeVoz'] ?? 0.52).toDouble();
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _salvarHistoricoLocal() async {
    try {
      final arq = await _arquivoHistorico();
      final payload = {
        'falaAtiva': _falaAtiva,
        'wakeWordAtiva': _wakeWordAtiva,
        'velocidadeVoz': _velocidadeVoz,
        'sessoes': _sessoes.map((s) => s.toJson()).toList(),
      };
      await arq.writeAsString(jsonEncode(payload));
    } catch (_) {}
  }

  Future<void> _inicializarTudo() async {
    await _carregarHistoricoLocal();
    await _configurarTts();
    await _configurarSpeech();
    _iniciarMonitorVigilia();
    await _saudacaoInicial();
  }

  Future<void> _configurarTts() async {
    await _tts.setLanguage('pt-BR');
    await _tts.setSpeechRate(_velocidadeVoz);
    await _tts.setPitch(1.05);
    _tts.setStartHandler(() {
      if (mounted) {
        setState(() {
          _falando = true;
          _statusTexto = 'B.E.L.I.N.H.A RESPONDENDO...';
        });
      }
    });
    _tts.setCompletionHandler(() {
      if (mounted) {
        setState(() {
          _falando = false;
          _statusTexto = _wakeWordAtiva
              ? 'MODO VIGÍLIA ("EI, BELINHA")'
              : 'AGUARDANDO COMANDO, SENHOR';
        });
        if (_wakeWordAtiva && !_ouvindoComando && !_processando) {
          _iniciarVigilia();
        }
      }
    });
    _tts.setErrorHandler((_) {
      if (mounted) {
        setState(() => _falando = false);
      }
    });
  }

  Future<void> _configurarSpeech() async {
    if (Platform.isAndroid || Platform.isIOS) {
      await Permission.microphone.request();
    }
    try {
      _speechDisponivel = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            setState(() {
              _ouvindoComando = false;
              _ouvindoVigilia = false;
            });
          }
        },
        onError: (_) {
          if (!mounted) return;
          setState(() {
            _ouvindoComando = false;
            _ouvindoVigilia = false;
          });
        },
      );
    } catch (_) {
      _speechDisponivel = false;
    }
  }

  void _iniciarMonitorVigilia() {
    _vigiliaTimer?.cancel();
    _vigiliaTimer = Timer.periodic(const Duration(milliseconds: 1400), (_) {
      if (!mounted) return;
      if (_wakeWordAtiva &&
          _speechDisponivel &&
          !_ouvindoComando &&
          !_ouvindoVigilia &&
          !_processando &&
          !_falando) {
        _iniciarVigilia();
      }
    });
  }

  Future<void> _iniciarVigilia() async {
    if (!_speechDisponivel || _ouvindoComando || _processando || _falando) {
      return;
    }
    try {
      setState(() {
        _ouvindoVigilia = true;
        _statusTexto = 'MODO VIGÍLIA ("EI, BELINHA")';
      });
      await _speech.listen(
        localeId: 'pt_BR',
        listenMode: stt.ListenMode.dictation,
        partialResults: true,
        listenFor: const Duration(seconds: 25),
        pauseFor: const Duration(seconds: 4),
        onResult: (result) {
          if (!mounted || !_ouvindoVigilia) return;
          final texto = result.recognizedWords.trim();
          final lower = texto.toLowerCase();

          if (lower.contains('belinha')) {
            _ouvindoVigilia = false;
            _speech.stop();
            final limpo = texto
                .replaceAll(
                  RegExp(r'\b(ei|hey|oi|ai|e)?\s*belinha[,!\.\?]*\s*',
                      caseSensitive: false),
                  '',
                )
                .trim();
            if (limpo.length >= 3) {
              _enviarMensagem(limpo);
            } else {
              _responderChamadaWakeWord();
            }
          }
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() => _ouvindoVigilia = false);
      }
    }
  }

  Future<void> _responderChamadaWakeWord() async {
    if (_falaAtiva) {
      await _falarTexto('Pois não, Senhor?');
      await Future.delayed(const Duration(milliseconds: 900));
    }
    if (mounted) {
      await _iniciarEscutaComando();
    }
  }

  Future<void> _iniciarEscutaComando() async {
    if (_falando) {
      await _tts.stop();
      setState(() => _falando = false);
    }
    if (_ouvindoVigilia) {
      _ouvindoVigilia = false;
      await _speech.stop();
      await Future.delayed(const Duration(milliseconds: 220));
    }

    if (!_speechDisponivel) {
      await _configurarSpeech();
    }
    if (!_speechDisponivel) {
      setState(() => _statusTexto = 'MICROFONE INDISPONÍVEL');
      return;
    }

    setState(() {
      _ouvindoComando = true;
      _transcricaoParcial = '';
      _statusTexto = 'OUVINDO O SENHOR...';
    });

    await _speech.listen(
      localeId: 'pt_BR',
      listenMode: stt.ListenMode.dictation,
      partialResults: true,
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 4),
      onResult: (result) {
        if (!mounted) return;
        setState(() {
          _transcricaoParcial = result.recognizedWords;
        });
        if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
          final falaFinal = result.recognizedWords.trim();
          setState(() {
            _ouvindoComando = false;
            _transcricaoParcial = '';
          });
          _enviarMensagem(falaFinal);
        }
      },
    );
  }

  Future<void> _pararEscutaComando() async {
    await _speech.stop();
    final textoCapturado = _transcricaoParcial.trim();
    setState(() {
      _ouvindoComando = false;
      _transcricaoParcial = '';
    });
    if (textoCapturado.isNotEmpty) {
      _enviarMensagem(textoCapturado);
    }
  }

  Future<void> _falarTexto(String texto) async {
    if (!_falaAtiva || texto.trim().isEmpty) {
      if (_wakeWordAtiva && !_ouvindoComando && !_processando) {
        _iniciarVigilia();
      }
      return;
    }
    if (_ouvindoVigilia || _ouvindoComando) {
      _ouvindoVigilia = false;
      _ouvindoComando = false;
      await _speech.stop();
    }
    await _tts.setSpeechRate(_velocidadeVoz);
    await _tts.speak(texto);
  }

  Future<void> _saudacaoInicial() async {
    if (_sessaoAtual.mensagens.isNotEmpty) {
      setState(() {
        _statusTexto = _wakeWordAtiva
            ? 'MODO VIGÍLIA ("EI, BELINHA")'
            : 'SISTEMAS PRONTOS, SENHOR';
      });
      _rolarParaFim();
      return;
    }

    setState(() {
      _processando = true;
      _statusTexto = 'SINCRONIZANDO FONTES E MEMÓRIA...';
    });

    try {
      final resp = await http
          .post(
            Uri.parse(backendUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'texto': '', 'evento': 'app_aberto'}),
          )
          .timeout(const Duration(seconds: 35));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        final respostaTexto =
            (data['resposta'] ?? 'Sistemas online, Senhor.').toString();
        _adicionarMensagem('belinha', respostaTexto);
        await _falarTexto(respostaTexto);
      }
    } catch (_) {
      const fallback = 'Sistemas online e prontos, Senhor.';
      _adicionarMensagem('belinha', fallback);
      await _falarTexto(fallback);
    } finally {
      if (mounted) {
        setState(() {
          _processando = false;
          _statusTexto = _wakeWordAtiva
              ? 'MODO VIGÍLIA ("EI, BELINHA")'
              : 'AGUARDANDO COMANDO, SENHOR';
        });
      }
    }
  }

  void _adicionarMensagem(
    String remetente,
    String texto, {
    String? imagemBase64,
    String modo = 'normal',
  }) {
    setState(() {
      if (_sessaoAtual.mensagens.isEmpty &&
          remetente == 'usuario' &&
          texto.trim().isNotEmpty) {
        _sessaoAtual.titulo = texto.trim().length > 28
            ? '${texto.trim().substring(0, 28)}...'
            : texto.trim();
      }
      _sessaoAtual.mensagens.add(
        MensagemChat(
          remetente: remetente,
          texto: texto,
          imagemBase64: imagemBase64,
          modo: modo,
        ),
      );
    });
    _salvarHistoricoLocal();
    _rolarParaFim();
  }

  void _rolarParaFim() {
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

  Future<void> _selecionarImagem() async {
    if (Platform.isAndroid || Platform.isIOS) {
      final escolha = await showModalBottomSheet<ImageSource>(
        context: context,
        backgroundColor: const Color(0xFF0A192F),
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading:
                    const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                title: const Text('Tirar Foto Agora'),
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              ListTile(
                leading:
                    const Icon(Icons.photo_library, color: Color(0xFF00FF88)),
                title: const Text('Escolher da Galeria'),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
            ],
          ),
        ),
      );
      if (escolha == null) return;
      final file = await _picker.pickImage(
        source: escolha,
        maxWidth: 1024,
        imageQuality: 82,
      );
      if (file != null) {
        final bytes = await file.readAsBytes();
        setState(() => _imagemPendenteBase64 = base64Encode(bytes));
      }
    } else {
      final file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        imageQuality: 82,
      );
      if (file != null) {
        final bytes = await file.readAsBytes();
        setState(() => _imagemPendenteBase64 = base64Encode(bytes));
      }
    }
  }

  Future<void> _enviarMensagem([String? textoForcado]) async {
    final texto = (textoForcado ?? _textController.text).trim();
    final imgEnviar = _imagemPendenteBase64;
    final modoEnviar = _modoCamera;

    if (texto.isEmpty && imgEnviar == null) return;

    _textController.clear();
    setState(() {
      _imagemPendenteBase64 = null;
      _processando = true;
      _statusTexto = 'PROCESSANDO DADOS...';
    });

    if (_ouvindoVigilia || _ouvindoComando) {
      _ouvindoVigilia = false;
      _ouvindoComando = false;
      await _speech.stop();
    }

    final textoExibicao = texto.isNotEmpty
        ? texto
        : (modoEnviar == 'medicao'
            ? 'Analisar e medir esta imagem'
            : modoEnviar == 'especulacao'
                ? 'Fazer especulação visual nesta imagem'
                : 'Analisar esta imagem');

    _adicionarMensagem(
      'usuario',
      textoExibicao,
      imagemBase64: imgEnviar,
      modo: modoEnviar,
    );

    try {
      final resp = await http
          .post(
            Uri.parse(backendUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'texto': textoExibicao,
              'evento': 'conversa',
              'modo': modoEnviar,
              'imagem_base64': imgEnviar,
            }),
          )
          .timeout(const Duration(seconds: 55));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        final respostaTexto =
            (data['resposta'] ?? 'Sem resposta no momento, Senhor.').toString();
        final imgResposta = data['imagem_base64'] as String?;

        _adicionarMensagem(
          'belinha',
          respostaTexto,
          imagemBase64: imgResposta,
          modo: modoEnviar,
        );
        await _falarTexto(respostaTexto);
      } else {
        const msgErro =
            'Senhor, houve uma instabilidade na comunicação com o núcleo.';
        _adicionarMensagem('belinha', msgErro);
        await _falarTexto(msgErro);
      }
    } catch (_) {
      const msgTimeout =
          'Senhor, o servidor demorou a responder. Tente novamente em instantes.';
      _adicionarMensagem('belinha', msgTimeout);
      await _falarTexto(msgTimeout);
    } finally {
      if (mounted) {
        setState(() {
          _processando = false;
          _statusTexto = _wakeWordAtiva
              ? 'MODO VIGÍLIA ("EI, BELINHA")'
              : 'AGUARDANDO COMANDO, SENHOR';
        });
      }
    }
  }

  Future<void> _alternarSegundoPlano(bool ativar) async {
    if (!(Platform.isAndroid || Platform.isIOS)) {
      setState(() => _segundoPlanoAtivo = ativar);
      return;
    }
    if (ativar) {
      await Permission.notification.request();
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'belinha_bg_channel',
          channelName: 'B.E.L.I.N.H.A Escuta Ativa',
          channelDescription: 'Mantém o sistema pronto em segundo plano',
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
        ),
        iosNotificationOptions: const IOSNotificationOptions(),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.repeat(5000),
          autoRunOnBoot: false,
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
      await FlutterForegroundTask.startService(
        notificationTitle: 'B.E.L.I.N.H.A // Online',
        notificationText: 'Escuta ativa em segundo plano, Senhor.',
        callback: startCallback,
      );
      setState(() => _segundoPlanoAtivo = true);
    } else {
      await FlutterForegroundTask.stopService();
      setState(() => _segundoPlanoAtivo = false);
    }
  }

  void _criarNovaSessao() {
    setState(() {
      _sessoes.insert(
        0,
        SessaoConversa(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          titulo: 'Conversa ${_sessoes.length + 1}',
        ),
      );
      _indiceSessaoAtual = 0;
    });
    _salvarHistoricoLocal();
  }

  void _abrirConfiguracoes() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF071324),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFF00E5FF).withOpacity(0.4),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Row(
                    children: [
                      Icon(Icons.tune, color: Color(0xFF00E5FF)),
                      SizedBox(width: 10),
                      Text(
                        'CONFIGURAÇÕES DO SISTEMA',
                        style: TextStyle(
                          color: Color(0xFF00E5FF),
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.4,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: const Color(0xFF00E5FF),
                    title: const Text('Fala da B.E.L.I.N.H.A (Áudio)'),
                    subtitle: Text(
                      _falaAtiva
                          ? 'Ativada — ela responde em voz alta'
                          : 'Desativada — modo silencioso (apenas leitura)',
                      style: const TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                    value: _falaAtiva,
                    onChanged: (val) async {
                      if (!val) await _tts.stop();
                      setState(() {
                        _falaAtiva = val;
                        if (!val) _falando = false;
                      });
                      setModalState(() {});
                      _salvarHistoricoLocal();
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: const Color(0xFF00FF88),
                    title: const Text('Ativação por Voz ("Ei, Belinha")'),
                    subtitle: Text(
                      _wakeWordAtiva
                          ? 'Modo Vigília ativo'
                          : 'Pausado — use o botão do microfone',
                      style: const TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                    value: _wakeWordAtiva,
                    onChanged: (val) async {
                      setState(() => _wakeWordAtiva = val);
                      setModalState(() {});
                      if (val) {
                        _iniciarVigilia();
                      } else {
                        _ouvindoVigilia = false;
                        await _speech.stop();
                      }
                      _salvarHistoricoLocal();
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeColor: const Color(0xFF00E5FF),
                    title: const Text('Operação em Segundo Plano'),
                    subtitle: const Text(
                      'Mantém o serviço ativo com a tela apagada',
                      style: TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                    value: _segundoPlanoAtivo,
                    onChanged: (val) async {
                      await _alternarSegundoPlano(val);
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Velocidade da Voz: ${(_velocidadeVoz * 100).round()}%',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  Slider(
                    value: _velocidadeVoz,
                    min: 0.30,
                    max: 0.80,
                    activeColor: const Color(0xFF00E5FF),
                    onChanged: (v) {
                      setState(() => _velocidadeVoz = v);
                      setModalState(() {});
                      _salvarHistoricoLocal();
                    },
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.redAccent,
                        side: const BorderSide(color: Colors.redAccent),
                      ),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Limpar Conversa Atual'),
                      onPressed: () {
                        setState(() => _sessaoAtual.mensagens.clear());
                        _salvarHistoricoLocal();
                        Navigator.pop(ctx);
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _aplicarFiltroVisual(Widget imagemWidget, String modo) {
    if (modo == 'termico') {
      return Stack(
        children: [
          ColorFiltered(
            colorFilter: const ColorFilter.matrix([
              1.6, -0.4, -0.4, 0, 30,
              -0.3, 1.4, -0.5, 0, 20,
              -0.6, -0.5, 1.8, 0, 40,
              0, 0, 0, 1, 0,
            ]),
            child: imagemWidget,
          ),
          Positioned(
            top: 6,
            left: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              color: Colors.black87,
              child: const Text(
                'HUD TÉRMICO (SIMULAÇÃO)',
                style: TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (modo == 'raiox') {
      return Stack(
        children: [
          ColorFiltered(
            colorFilter: const ColorFilter.matrix([
              -0.5, -0.5, -0.5, 0, 210,
              -0.2, 0.3, 0.7, 0, 140,
              0.2, 0.7, 1.2, 0, 180,
              0, 0, 0, 1, 0,
            ]),
            child: imagemWidget,
          ),
          Positioned(
            top: 6,
            left: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              color: Colors.black87,
              child: const Text(
                'HUD RAIO-X / BLUEPRINT (SIMULAÇÃO)',
                style: TextStyle(
                  color: Color(0xFF00E5FF),
                  fontSize: 9,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      );
    }
    return imagemWidget;
  }

  Widget _buildDrawerHistorico() {
    return Drawer(
      backgroundColor: const Color(0xFF06101E),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const Icon(Icons.history, color: Color(0xFF00E5FF)),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'MEMÓRIA DE SESSÕES',
                      style: TextStyle(
                        color: Color(0xFF00E5FF),
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_circle_outline,
                        color: Color(0xFF00FF88)),
                    tooltip: 'Nova Conversa',
                    onPressed: () {
                      _criarNovaSessao();
                      Navigator.pop(context);
                    },
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: _sessoes.length,
                itemBuilder: (context, index) {
                  final s = _sessoes[index];
                  final selecionada = index == _indiceSessaoAtual;
                  return ListTile(
                    selected: selecionada,
                    selectedTileColor:
                        const Color(0xFF00E5FF).withOpacity(0.12),
                    leading: Icon(
                      Icons.chat_bubble_outline,
                      size: 18,
                      color: selecionada
                          ? const Color(0xFF00E5FF)
                          : Colors.white54,
                    ),
                    title: Text(
                      s.titulo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selecionada ? Colors.white : Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Text(
                      '${s.mensagens.length} mensagens',
                      style:
                          const TextStyle(color: Colors.white38, fontSize: 11),
                    ),
                    trailing: _sessoes.length > 1
                        ? IconButton(
                            icon: const Icon(Icons.close,
                                size: 16, color: Colors.white38),
                            onPressed: () {
                              setState(() {
                                _sessoes.removeAt(index);
                                if (_indiceSessaoAtual >= _sessoes.length) {
                                  _indiceSessaoAtual = _sessoes.length - 1;
                                }
                              });
                              _salvarHistoricoLocal();
                            },
                          )
                        : null,
                    onTap: () {
                      setState(() => _indiceSessaoAtual = index);
                      Navigator.pop(context);
                      _rolarParaFim();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSeletorModosCamera() {
    final modos = [
      {'id': 'normal', 'label': 'NORMAL', 'icon': Icons.visibility},
      {'id': 'termico', 'label': 'TÉRMICO', 'icon': Icons.thermostat},
      {'id': 'raiox', 'label': 'RAIO-X', 'icon': Icons.grid_on},
      {'id': 'medicao', 'label': 'MEDIR', 'icon': Icons.straighten},
      {'id': 'especulacao', 'label': 'ESPECULAR', 'icon': Icons.auto_fix_high},
    ];

    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: modos.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final m = modos[index];
          final id = m['id'] as String;
          final ativo = _modoCamera == id;
          final corAtiva = id == 'termico'
              ? Colors.orangeAccent
              : id == 'medicao' || id == 'especulacao'
                  ? const Color(0xFF00FF88)
                  : const Color(0xFF00E5FF);

          return InkWell(
            onTap: () {
              setState(() {
                _modoCamera = (ativo && id != 'normal') ? 'normal' : id;
              });
            },
            borderRadius: BorderRadius.circular(18),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: ativo
                    ? corAtiva.withOpacity(0.18)
                    : const Color(0xFF0A192F),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: ativo ? corAtiva : Colors.white12,
                  width: ativo ? 1.4 : 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    m['icon'] as IconData,
                    size: 14,
                    color: ativo ? corAtiva : Colors.white60,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    m['label'] as String,
                    style: TextStyle(
                      color: ativo ? corAtiva : Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBalaoMensagem(MensagemChat msg) {
    final ehUsuario = msg.remetente == 'usuario';
    return Align(
      alignment: ehUsuario ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 12),
        padding: const EdgeInsets.all(12),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.82,
        ),
        decoration: BoxDecoration(
          color: ehUsuario
              ? const Color(0xFF00E5FF).withOpacity(0.14)
              : const Color(0xFF0A192F),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: ehUsuario
                ? const Color(0xFF00E5FF).withOpacity(0.45)
                : Colors.white12,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  ehUsuario ? 'SENHOR' : 'B.E.L.I.N.H.A',
                  style: TextStyle(
                    color: ehUsuario
                        ? const Color(0xFF00E5FF)
                        : const Color(0xFF00FF88),
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.1,
                  ),
                ),
                if (msg.modo != 'normal') ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(
                      color: Colors.white10,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      msg.modo.toUpperCase(),
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 9),
                    ),
                  ),
                ],
              ],
            ),
            if (msg.imagemBase64 != null && msg.imagemBase64!.isNotEmpty) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _aplicarFiltroVisual(
                  Image.memory(
                    base64Decode(msg.imagemBase64!),
                    height: 180,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                  msg.modo,
                ),
              ),
            ],
            if (msg.texto.isNotEmpty) ...[
              const SizedBox(height: 6),
              SelectableText(
                msg.texto,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  height: 1.38,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final corNucleo = _ouvindoComando
        ? const Color(0xFF00FF88)
        : _processando
            ? Colors.amberAccent
            : const Color(0xFF00E5FF);

    return Scaffold(
      drawer: _buildDrawerHistorico(),
      appBar: AppBar(
        backgroundColor: const Color(0xFF06101E),
        elevation: 0,
        titleSpacing: 0,
        title: Row(
          children: [
            AnimatedBuilder(
              animation: _pulseController,
              builder: (_, __) {
                final escala = 0.88 + (_pulseController.value * 0.22);
                return Transform.scale(
                  scale: escala,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: corNucleo,
                      boxShadow: [
                        BoxShadow(
                          color: corNucleo.withOpacity(0.7),
                          blurRadius: 10,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'B.E.L.I.N.H.A',
                    style: TextStyle(
                      color: Color(0xFF00E5FF),
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      letterSpacing: 1.6,
                    ),
                  ),
                  Text(
                    _statusTexto,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 10,
                      letterSpacing: 0.8,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined, color: Color(0xFF00E5FF)),
            tooltip: 'Configurações',
            onPressed: _abrirConfiguracoes,
          ),
        ],
      ),
      body: Column(
        children: [
          // Feed de mensagens anteriores da conversa atual
          Expanded(
            child: _sessaoAtual.mensagens.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.blur_circular,
                          size: 64,
                          color: corNucleo.withOpacity(0.65),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Fale, digite ou envie uma imagem, Senhor.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white60, fontSize: 14),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: _sessaoAtual.mensagens.length,
                    itemBuilder: (context, index) =>
                        _buildBalaoMensagem(_sessaoAtual.mensagens[index]),
                  ),
          ),

          // Transcrição ao vivo quando estiver falando
          if (_ouvindoComando && _transcricaoParcial.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF00FF88).withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF00FF88)),
              ),
              child: Text(
                _transcricaoParcial,
                style: const TextStyle(color: Color(0xFF00FF88), fontSize: 13),
              ),
            ),

          // Pré-visualização da foto selecionada (com filtro Térmico/Raio-X ao vivo)
          if (_imagemPendenteBase64 != null)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFF0A192F),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF00E5FF)),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: _aplicarFiltroVisual(
                      Image.memory(
                        base64Decode(_imagemPendenteBase64!),
                        width: 64,
                        height: 64,
                        fit: BoxFit.cover,
                      ),
                      _modoCamera,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Imagem pronta (${_modoCamera.toUpperCase()}). Descreva o que deseja analisar ou envie.',
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: () =>
                        setState(() => _imagemPendenteBase64 = null),
                  ),
                ],
              ),
            ),

          // Faixa de Modos de Câmera / Visão (única config junto da conversa)
          const SizedBox(height: 4),
          _buildSeletorModosCamera(),
          const SizedBox(height: 8),

          // Barra inferior: Câmera + Texto + Enviar + Microfone
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
            decoration: const BoxDecoration(
              color: Color(0xFF06101E),
              border: Border(top: BorderSide(color: Colors.white12)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.camera_alt_outlined,
                        color: Color(0xFF00E5FF)),
                    tooltip: 'Câmera ou Galeria',
                    onPressed: _selecionarImagem,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'Comando ou pergunta...',
                        hintStyle: const TextStyle(color: Colors.white38),
                        filled: true,
                        fillColor: const Color(0xFF0A192F),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onSubmitted: (_) => _enviarMensagem(),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: const Icon(Icons.send, color: Color(0xFF00E5FF)),
                    onPressed: () => _enviarMensagem(),
                  ),
                  GestureDetector(
                    onTap: _ouvindoComando
                        ? _pararEscutaComando
                        : _iniciarEscutaComando,
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _ouvindoComando
                            ? const Color(0xFF00FF88)
                            : const Color(0xFF00E5FF).withOpacity(0.18),
                        border: Border.all(
                          color: _ouvindoComando
                              ? const Color(0xFF00FF88)
                              : const Color(0xFF00E5FF),
                        ),
                      ),
                      child: Icon(
                        _ouvindoComando ? Icons.stop : Icons.mic,
                        color: _ouvindoComando
                            ? Colors.black
                            : const Color(0xFF00E5FF),
                      ),
                    ),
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
