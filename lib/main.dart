import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && Platform.isAndroid) {
    FlutterForegroundTask.initCommunicationPort();
  }
  runApp(const BelinhaApp());
}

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

class MensagemChat {
  final String papel;
  final String texto;
  final String? imagemBase64;
  final String modoUsado;
  final String horario;

  MensagemChat({
    required this.papel,
    required this.texto,
    this.imagemBase64,
    this.modoUsado = 'NORMAL',
    required this.horario,
  });

  Map<String, dynamic> toJson() => {
        'papel': papel,
        'texto': texto,
        'imagemBase64': imagemBase64,
        'modoUsado': modoUsado,
        'horario': horario,
      };

  factory MensagemChat.fromJson(Map<String, dynamic> json) => MensagemChat(
        papel: json['papel'] ?? 'belinha',
        texto: json['texto'] ?? '',
        imagemBase64: json['imagemBase64'],
        modoUsado: json['modoUsado'] ?? 'NORMAL',
        horario: json['horario'] ?? '',
      );
}

class ConversaSalva {
  final String id;
  String titulo;
  String atualizadaEm;
  List<MensagemChat> mensagens;

  ConversaSalva({
    required this.id,
    required this.titulo,
    required this.atualizadaEm,
    required this.mensagens,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'titulo': titulo,
        'atualizadaEm': atualizadaEm,
        'mensagens': mensagens.map((m) => m.toJson()).toList(),
      };

  factory ConversaSalva.fromJson(Map<String, dynamic> json) => ConversaSalva(
        id: json['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
        titulo: json['titulo'] ?? 'Nova Sessão',
        atualizadaEm: json['atualizadaEm'] ?? '',
        mensagens: (json['mensagens'] as List<dynamic>? ?? [])
            .map((e) => MensagemChat.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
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
        primaryColor: const Color(0xFF00E5FF),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFF00FF88),
          surface: Color(0xFF081424),
        ),
      ),
      home: const TelaPrincipalBelinha(),
    );
  }
}

class TelaPrincipalBelinha extends StatefulWidget {
  const TelaPrincipalBelinha({super.key});

  @override
  State<TelaPrincipalBelinha> createState() => _TelaPrincipalBelinhaState();
}

class _TelaPrincipalBelinhaState extends State<TelaPrincipalBelinha>
    with SingleTickerProviderStateMixin {
  final String _baseUrl = 'https://belinha-cerebro.onrender.com';

  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _textoController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  late AnimationController _animController;
  Timer? _vigiliaTimer;

  bool _speechDisponivel = false;
  bool _ouvindoComando = false;
  bool _ouvindoVigilia = false;
  bool _processando = false;
  bool _falando = false;

  bool _vozAtiva = true;
  bool _eiBelinhaAtivo = true;
  bool _segundoPlanoAtivo = false;
  double _velocidadeVoz = 0.52;

  String _modoCamera = 'NORMAL';
  String _statusTexto = 'INICIALIZANDO NÚCLEOS...';
  String _transcricaoParcial = '';
  Uint8List? _imagemSelecionadaBytes;
  String? _imagemSelecionadaBase64;

  List<ConversaSalva> _conversas = [];
  int _indiceConversaAtual = 0;

  ConversaSalva get _conversaAtual {
    if (_conversas.isEmpty) {
      _conversas.add(
        ConversaSalva(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          titulo: 'Sessão Principal',
          atualizadaEm: _horaAtual(),
          mensagens: [],
        ),
      );
    }
    if (_indiceConversaAtual >= _conversas.length) {
      _indiceConversaAtual = 0;
    }
    return _conversas[_indiceConversaAtual];
  }

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();

    _inicializarSistema();
  }

  String _horaAtual() {
    final agora = DateTime.now();
    final h = agora.hour.toString().padLeft(2, '0');
    final m = agora.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  Future<void> _inicializarSistema() async {
    await _carregarHistoricoLocal();
    await _configurarTts();
    await _configurarSpeech();
    if (!kIsWeb && Platform.isAndroid) {
      _configurarForegroundTask();
    }

    _iniciarMonitorVigilia();

    if (_conversaAtual.mensagens.isEmpty) {
      await _enviarParaBelinha(texto: '', evento: 'app_aberto', silenciosoUsuario: true);
    } else {
      setState(() {
        _statusTexto = 'PRONTO, SENHOR';
      });
    }
  }

  void _configurarForegroundTask() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'belinha_escute_channel',
        channelName: 'B.E.L.I.N.H.A Escuta Ativa',
        channelDescription: 'Mantém a B.E.L.I.N.H.A pronta em segundo plano.',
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
  }

  Future<void> _alternarSegundoPlano(bool ativar) async {
    if (kIsWeb || !Platform.isAndroid) {
      setState(() => _segundoPlanoAtivo = ativar);
      return;
    }

    if (ativar) {
      await Permission.notification.request();
      await Permission.ignoreBatteryOptimizations.request();
      await FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: 'B.E.L.I.N.H.A // OPERACIONAL',
        notificationText: 'Aguardando comando "Ei, Belinha"...',
        callback: startCallback,
      );
    } else {
      await FlutterForegroundTask.stopService();
    }

    setState(() => _segundoPlanoAtivo = ativar);
  }

  Future<void> _configurarTts() async {
    await _tts.setLanguage('pt-BR');
    await _tts.setSpeechRate(_velocidadeVoz);
    await _tts.setPitch(1.05);

    _tts.setStartHandler(() {
      if (mounted) {
        setState(() {
          _falando = true;
          _statusTexto = 'TRANSMITINDO RESPOSTA...';
        });
      }
    });

    _tts.setCompletionHandler(() {
      if (mounted) {
        setState(() {
          _falando = false;
          _statusTexto = _eiBelinhaAtivo ? 'VIGÍLIA ATIVA ("EI, BELINHA")' : 'AGUARDANDO COMANDO';
        });
      }
    });

    _tts.setCancelHandler(() {
      if (mounted) {
        setState(() {
          _falando = false;
          _statusTexto = 'AGUARDANDO COMANDO';
        });
      }
    });
  }

  Future<void> _configurarSpeech() async {
    try {
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        await Permission.microphone.request();
      }
      final ok = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            setState(() {
              _ouvindoComando = false;
              _ouvindoVigilia = false;
            });
          }
        },
        onError: (err) {
          if (!mounted) return;
          setState(() {
            _ouvindoComando = false;
            _ouvindoVigilia = false;
          });
        },
      );
      if (mounted) {
        setState(() => _speechDisponivel = ok);
      }
    } catch (_) {}
  }

  void _iniciarMonitorVigilia() {
    _vigiliaTimer?.cancel();
    _vigiliaTimer = Timer.periodic(const Duration(milliseconds: 1400), (_) {
      if (!mounted) return;
      if (_eiBelinhaAtivo &&
          _speechDisponivel &&
          !_ouvindoComando &&
          !_ouvindoVigilia &&
          !_processando &&
          !_falando) {
        _iniciarEscutaVigilia();
      }
    });
  }

  Future<void> _iniciarEscutaVigilia() async {
    if (_ouvindoComando || _ouvindoVigilia || _processando || _falando) return;
    try {
      setState(() {
        _ouvindoVigilia = true;
        _statusTexto = 'VIGÍLIA ("EI, BELINHA")';
      });

      await _speech.listen(
        localeId: 'pt_BR',
        listenFor: const Duration(seconds: 20),
        pauseFor: const Duration(seconds: 3),
        partialResults: true,
        cancelOnError: true,
        onResult: (result) {
          if (!mounted) return;
          final texto = result.recognizedWords.toLowerCase().trim();
          if (texto.isEmpty) return;

          setState(() {
            _transcricaoParcial = texto;
          });

          final gatilhos = [
            'ei belinha',
            'ei, belinha',
            'e belinha',
            'ai belinha',
            'hey belinha',
            'oi belinha',
            'belinha',
          ];

          String? gatilhoAchado;
          for (final g in gatilhos) {
            if (texto.contains(g)) {
              gatilhoAchado = g;
              break;
            }
          }

          if (gatilhoAchado != null) {
            final idx = texto.indexOf(gatilhoAchado);
            final resto = texto.substring(idx + gatilhoAchado.length).trim();

            if (result.finalResult) {
              _aoDetectarWakeWord(resto);
            }
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _ouvindoVigilia = false);
    }
  }

  Future<void> _aoDetectarWakeWord(String comandoDireto) async {
    await _speech.stop();
    if (!mounted) return;

    setState(() {
      _ouvindoVigilia = false;
      _transcricaoParcial = '';
    });

    if (comandoDireto.length >= 3) {
      await _enviarParaBelinha(texto: comandoDireto);
    } else {
      if (_vozAtiva) {
        setState(() => _falando = true);
        await _tts.speak('Pois não, Senhor?');
        await Future.delayed(const Duration(milliseconds: 1100));
        if (mounted) setState(() => _falando = false);
      }
      await _iniciarEscutaComandoDireto();
    }
  }

  Future<void> _iniciarEscutaComandoDireto() async {
    if (!_speechDisponivel) {
      await _configurarSpeech();
    }
    if (!_speechDisponivel) return;

    await _tts.stop();
    await _speech.stop();
    await Future.delayed(const Duration(milliseconds: 220));

    if (!mounted) return;
    setState(() {
      _falando = false;
      _ouvindoVigilia = false;
      _ouvindoComando = true;
      _transcricaoParcial = '';
      _statusTexto = 'OUVINDO O SENHOR...';
    });

    await _speech.listen(
      localeId: 'pt_BR',
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 4),
      partialResults: true,
      onResult: (result) {
        if (!mounted) return;
        setState(() {
          _transcricaoParcial = result.recognizedWords;
        });

        if (result.finalResult) {
          final falado = result.recognizedWords.trim();
          setState(() {
            _ouvindoComando = false;
            _transcricaoParcial = '';
          });
          if (falado.isNotEmpty) {
            _enviarParaBelinha(texto: falado);
          } else {
            setState(() => _statusTexto = 'AGUARDANDO COMANDO');
          }
        }
      },
    );
  }

  Future<void> _pararEscutaManual() async {
    await _speech.stop();
    if (!mounted) return;
    final textoCapturado = _transcricaoParcial.trim();
    setState(() {
      _ouvindoComando = false;
      _transcricaoParcial = '';
    });
    if (textoCapturado.isNotEmpty) {
      await _enviarParaBelinha(texto: textoCapturado);
    } else {
      setState(() => _statusTexto = 'AGUARDANDO COMANDO');
    }
  }

  Future<void> _selecionarImagem(ImageSource origem) async {
    try {
      final XFile? arquivo = await _picker.pickImage(
        source: origem,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 85,
      );
      if (arquivo == null) return;

      final bytes = await arquivo.readAsBytes();
      setState(() {
        _imagemSelecionadaBytes = bytes;
        _imagemSelecionadaBase64 = base64Encode(bytes);
        _statusTexto = 'IMAGEM CARREGADA // MODO $_modoCamera';
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Não foi possível abrir a imagem: $e')),
      );
    }
  }

  void _abrirSeletorOrigemImagem() {
    if (kIsWeb || Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      _selecionarImagem(ImageSource.gallery);
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF081424),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'ENTRADA ÓPTICA // B.E.L.I.N.H.A',
                style: TextStyle(
                  color: Color(0xFF00E5FF),
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                title: const Text('Tirar Foto Agora (Câmera)'),
                onTap: () {
                  Navigator.pop(ctx);
                  _selecionarImagem(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library, color: Color(0xFF00FF88)),
                title: const Text('Escolher da Galeria'),
                onTap: () {
                  Navigator.pop(ctx);
                  _selecionarImagem(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _mapearModoParaServidor() {
    switch (_modoCamera) {
      case 'MEDIR':
        return 'medicao';
      case 'ESPECULAR':
        return 'especulacao';
      case 'TÉRMICO':
        return 'termico';
      case 'RAIO-X':
        return 'raiox';
      default:
        return 'normal';
    }
  }

  Future<void> _enviarParaBelinha({
    required String texto,
    String evento = 'conversa',
    bool silenciosoUsuario = false,
  }) async {
    final textoLimpo = texto.trim();
    final imgB64 = _imagemSelecionadaBase64;
    final modoAtual = _modoCamera;

    if (textoLimpo.isEmpty && imgB64 == null && evento == 'conversa') return;

    await _speech.stop();
    await _tts.stop();

    if (!silenciosoUsuario) {
      final msgUsuario = MensagemChat(
        papel: 'usuario',
        texto: textoLimpo.isNotEmpty
            ? textoLimpo
            : 'Analisar imagem no modo $modoAtual',
        imagemBase64: imgB64,
        modoUsado: modoAtual,
        horario: _horaAtual(),
      );

      setState(() {
        _conversaAtual.mensagens.add(msgUsuario);
        if (_conversaAtual.mensagens.length == 1 && textoLimpo.isNotEmpty) {
          _conversaAtual.titulo = textoLimpo.length > 28
              ? '${textoLimpo.substring(0, 28)}...'
              : textoLimpo;
        }
        _conversaAtual.atualizadaEm = _horaAtual();
      });
      _rolarParaFinal();
    }

    setState(() {
      _processando = true;
      _ouvindoVigilia = false;
      _ouvindoComando = false;
      _imagemSelecionadaBytes = null;
      _imagemSelecionadaBase64 = null;
      _statusTexto = 'PROCESSANDO NO NÚCLEO...';
    });

    try {
      final resp = await http
          .post(
            Uri.parse('$_baseUrl/conversar'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'texto': textoLimpo,
              'evento': evento,
              'imagem_base64': imgB64,
              'modo_visao': _mapearModoParaServidor(),
            }),
          )
          .timeout(const Duration(seconds: 75));

      String respostaTexto =
          'Senhor, houve uma oscilação na comunicação com o núcleo.';
      String? imagemGeradaB64;

      if (resp.statusCode == 200) {
        final dados = jsonDecode(utf8.decode(resp.bodyBytes));
        respostaTexto =
            (dados['resposta'] ?? respostaTexto).toString().trim();
        imagemGeradaB64 = dados['imagem_base64'];
      }

      if (!mounted) return;

      setState(() {
        _processando = false;
        _conversaAtual.mensagens.add(
          MensagemChat(
            papel: 'belinha',
            texto: respostaTexto,
            imagemBase64: imagemGeradaB64,
            modoUsado: modoAtual,
            horario: _horaAtual(),
          ),
        );
        _conversaAtual.atualizadaEm = _horaAtual();
        _statusTexto = _vozAtiva ? 'TRANSMITINDO RESPOSTA...' : 'RESPOSTA EXIBIDA';
      });

      await _salvarHistoricoLocal();
      _rolarParaFinal();

      if (_vozAtiva && respostaTexto.isNotEmpty) {
        await _tts.setSpeechRate(_velocidadeVoz);
        await _tts.speak(respostaTexto);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _processando = false;
        _conversaAtual.mensagens.add(
          MensagemChat(
            papel: 'belinha',
            texto:
                'Senhor, o servidor está despertando ou oscilou no momento. Tente novamente em alguns segundos.',
            horario: _horaAtual(),
          ),
        );
        _statusTexto = 'FALHA DE CONEXÃO';
      });
      await _salvarHistoricoLocal();
      _rolarParaFinal();
    }
  }

  void _rolarParaFinal() {
    Future.delayed(const Duration(milliseconds: 180), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<File?> _obterArquivoHistorico() async {
    if (kIsWeb) return null;
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/belinha_conversas_v13.json');
  }

  Future<void> _salvarHistoricoLocal() async {
    try {
      final file = await _obterArquivoHistorico();
      if (file == null) return;
      final listaJson = _conversas.map((c) => c.toJson()).toList();
      await file.writeAsString(jsonEncode(listaJson));
    } catch (_) {}
  }

  Future<void> _carregarHistoricoLocal() async {
    try {
      final file = await _obterArquivoHistorico();
      if (file == null || !await file.exists()) return;
      final conteudo = await file.readAsString();
      final lista = jsonDecode(conteudo) as List<dynamic>;
      if (lista.isNotEmpty && mounted) {
        setState(() {
          _conversas = lista
              .map((e) => ConversaSalva.fromJson(Map<String, dynamic>.from(e)))
              .toList();
          _indiceConversaAtual = 0;
        });
      }
    } catch (_) {}
  }

  void _criarNovaConversa() {
    setState(() {
      _conversas.insert(
        0,
        ConversaSalva(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          titulo: 'Nova Sessão (${_conversas.length + 1})',
          atualizadaEm: _horaAtual(),
          mensagens: [],
        ),
      );
      _indiceConversaAtual = 0;
    });
    _salvarHistoricoLocal();
  }

  void _abrirPainelConfiguracoes() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF071322),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.tune, color: Color(0xFF00E5FF)),
                    const SizedBox(width: 10),
                    const Text(
                      'CONFIGURAÇÕES // B.E.L.I.N.H.A',
                      style: TextStyle(
                        color: Color(0xFF00E5FF),
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.4,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const Divider(color: Colors.white12),
                SwitchListTile(
                  activeColor: const Color(0xFF00E5FF),
                  secondary: Icon(
                    _vozAtiva ? Icons.volume_up : Icons.volume_off,
                    color: _vozAtiva ? const Color(0xFF00E5FF) : Colors.grey,
                  ),
                  title: const Text('Fala da B.E.L.I.N.H.A'),
                  subtitle: Text(
                    _vozAtiva
                        ? 'Ativada (responde em voz alta e texto)'
                        : 'Desativada (modo silencioso apenas para leitura)',
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  value: _vozAtiva,
                  onChanged: (val) async {
                    if (!val) await _tts.stop();
                    setState(() => _vozAtiva = val);
                    setModalState(() {});
                  },
                ),
                SwitchListTile(
                  activeColor: const Color(0xFF00FF88),
                  secondary: Icon(
                    Icons.hearing,
                    color: _eiBelinhaAtivo ? const Color(0xFF00FF88) : Colors.grey,
                  ),
                  title: const Text('Ativação por Voz ("Ei, Belinha")'),
                  subtitle: const Text(
                    'Desperta automaticamente ao ouvir o nome dela',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  value: _eiBelinhaAtivo,
                  onChanged: (val) async {
                    if (!val) await _speech.stop();
                    setState(() {
                      _eiBelinhaAtivo = val;
                      _statusTexto =
                          val ? 'VIGÍLIA ("EI, BELINHA")' : 'AGUARDANDO COMANDO';
                    });
                    setModalState(() {});
                  },
                ),
                SwitchListTile(
                  activeColor: const Color(0xFF00E5FF),
                  secondary: Icon(
                    Icons.shield_moon,
                    color: _segundoPlanoAtivo
                        ? const Color(0xFF00E5FF)
                        : Colors.grey,
                  ),
                  title: const Text('Modo Segundo Plano (Android)'),
                  subtitle: const Text(
                    'Mantém o serviço ativo com notificação discreta',
                    style: TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  value: _segundoPlanoAtivo,
                  onChanged: (val) async {
                    await _alternarSegundoPlano(val);
                    setModalState(() {});
                  },
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Velocidade da Voz: ${(_velocidadeVoz * 2).toStringAsFixed(1)}x',
                        style: const TextStyle(
                            fontSize: 13, color: Colors.white70),
                      ),
                      Slider(
                        value: _velocidadeVoz,
                        min: 0.30,
                        max: 0.80,
                        activeColor: const Color(0xFF00E5FF),
                        onChanged: (v) {
                          setState(() => _velocidadeVoz = v);
                          setModalState(() {});
                        },
                      ),
                    ],
                  ),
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
                    label: const Text('Limpar Mensagens desta Sessão'),
                    onPressed: () {
                      setState(() {
                        _conversaAtual.mensagens.clear();
                      });
                      _salvarHistoricoLocal();
                      Navigator.pop(ctx);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  ColorFilter? _obterColorFilterHUD(String modo) {
    if (modo == 'TÉRMICO') {
      return const ColorFilter.matrix(<double>[
        1.6, -0.4, -0.4, 0, 30,
        -0.3, 1.3, -0.5, 0, 10,
        -0.8, -0.4, 1.8, 0, 60,
        0, 0, 0, 1, 0,
      ]);
    }
    if (modo == 'RAIO-X') {
      return const ColorFilter.matrix(<double>[
        -0.4, -0.4, -0.4, 0, 210,
        -0.2, 0.2, 0.4, 0, 180,
        0.2, 0.5, 0.9, 0, 255,
        0, 0, 0, 1, 0,
      ]);
    }
    return null;
  }

  Widget _aplicarFiltroVisual(Widget child, String modo) {
    final filtro = _obterColorFilterHUD(modo);
    if (filtro == null) return child;
    return ColorFiltered(colorFilter: filtro, child: child);
  }

  @override
  void dispose() {
    _vigiliaTimer?.cancel();
    _animController.dispose();
    _textoController.dispose();
    _scrollController.dispose();
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final corAtiva = _ouvindoComando
        ? const Color(0xFF00FF88)
        : _processando
            ? const Color(0xFFFFB300)
            : const Color(0xFF00E5FF);

    return Scaffold(
      drawer: Drawer(
        backgroundColor: const Color(0xFF06101E),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                child: Row(
                  children: [
                    const Icon(Icons.history, color: Color(0xFF00E5FF)),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'CONVERSAS ANTERIORES',
                        style: TextStyle(
                          color: Color(0xFF00E5FF),
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.2,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00E5FF).withOpacity(0.18),
                      foregroundColor: const Color(0xFF00E5FF),
                      side: const BorderSide(color: Color(0xFF00E5FF)),
                    ),
                    icon: const Icon(Icons.add),
                    label: const Text('Nova Conversa'),
                    onPressed: () {
                      _criarNovaConversa();
                      Navigator.pop(context);
                    },
                  ),
                ),
              ),
              const Divider(color: Colors.white12),
              Expanded(
                child: ListView.builder(
                  itemCount: _conversas.length,
                  itemBuilder: (ctx, i) {
                    final conv = _conversas[i];
                    final selecionada = i == _indiceConversaAtual;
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
                        conv.titulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selecionada ? Colors.white : Colors.white70,
                          fontSize: 14,
                        ),
                      ),
                      subtitle: Text(
                        '${conv.mensagens.length} msgs • ${conv.atualizadaEm}',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.white38),
                      ),
                      trailing: _conversas.length > 1
                          ? IconButton(
                              icon: const Icon(Icons.delete_outline,
                                  size: 18, color: Colors.white38),
                              onPressed: () {
                                setState(() {
                                  _conversas.removeAt(i);
                                  if (_indiceConversaAtual >=
                                      _conversas.length) {
                                    _indiceConversaAtual = 0;
                                  }
                                });
                                _salvarHistoricoLocal();
                              },
                            )
                          : null,
                      onTap: () {
                        setState(() => _indiceConversaAtual = i);
                        Navigator.pop(context);
                        _rolarParaFinal();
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
        backgroundColor: const Color(0xFF050E1A),
        elevation: 0,
        centerTitle: true,
        title: Column(
          children: [
            const Text(
              'B.E.L.I.N.H.A',
              style: TextStyle(
                color: Color(0xFF00E5FF),
                fontWeight: FontWeight.bold,
                letterSpacing: 3,
                fontSize: 16,
              ),
            ),
            Text(
              _statusTexto,
              style: TextStyle(
                color: corAtiva.withOpacity(0.85),
                fontSize: 10,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Configurações',
            icon: const Icon(Icons.settings, color: Color(0xFF00E5FF)),
            onPressed: _abrirPainelConfiguracoes,
          ),
        ],
      ),
      body: Column(
        children: [
          // Reator Compacto + Transcrição ao Vivo
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
            decoration: const BoxDecoration(
              color: Color(0xFF050E1A),
              border: Border(
                bottom: BorderSide(color: Color(0xFF0E2942), width: 1),
              ),
            ),
            child: Row(
              children: [
                AnimatedBuilder(
                  animation: _animController,
                  builder: (_, __) {
                    return CustomPaint(
                      size: const Size(42, 42),
                      painter: _ReatorMiniPainter(
                        progresso: _animController.value,
                        cor: corAtiva,
                        ativo: _ouvindoComando || _falando || _processando,
                      ),
                    );
                  },
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _transcricaoParcial.isNotEmpty
                        ? '"$_transcricaoParcial"'
                        : (_processando
                            ? 'Analisando dados e fontes...'
                            : (_falando
                                ? 'Reproduzindo resposta em áudio...'
                                : 'Histórico sincronizado • Modo $_modoCamera')),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _transcricaoParcial.isNotEmpty
                          ? const Color(0xFF00FF88)
                          : Colors.white60,
                      fontSize: 12,
                    ),
                  ),
                ),
                if (_falando)
                  IconButton(
                    tooltip: 'Parar fala agora',
                    icon: const Icon(Icons.stop_circle,
                        color: Colors.redAccent, size: 24),
                    onPressed: () => _tts.stop(),
                  ),
              ],
            ),
          ),

          // Feed de Mensagens Anteriores (Chat Rolável)
          Expanded(
            child: _conversaAtual.mensagens.isEmpty
                ? Center(
                    child: Text(
                      'Nenhuma mensagem nesta sessão.
Fale, digite ou envie uma imagem, Senhor.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.35),
                        fontSize: 13,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                    itemCount: _conversaAtual.mensagens.length,
                    itemBuilder: (ctx, index) {
                      final msg = _conversaAtual.mensagens[index];
                      final isUser = msg.papel == 'usuario';

                      return Align(
                        alignment: isUser
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          margin: const EdgeInsets.symmetric(vertical: 5),
                          padding: const EdgeInsets.all(12),
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.82,
                          ),
                          decoration: BoxDecoration(
                            color: isUser
                                ? const Color(0xFF0B2942)
                                : const Color(0xFF081626),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isUser
                                  ? const Color(0xFF00E5FF).withOpacity(0.45)
                                  : const Color(0xFF153759),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    isUser ? 'SENHOR' : 'B.E.L.I.N.H.A',
                                    style: TextStyle(
                                      color: isUser
                                          ? const Color(0xFF00FF88)
                                          : const Color(0xFF00E5FF),
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 1.1,
                                    ),
                                  ),
                                  if (msg.modoUsado != 'NORMAL') ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF00E5FF)
                                            .withOpacity(0.15),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        msg.modoUsado,
                                        style: const TextStyle(
                                          color: Color(0xFF00E5FF),
                                          fontSize: 9,
                                        ),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 8),
                                  Text(
                                    msg.horario,
                                    style: const TextStyle(
                                      color: Colors.white38,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                              if (msg.imagemBase64 != null &&
                                  msg.imagemBase64!.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Stack(
                                    children: [
                                      _aplicarFiltroVisual(
                                        Image.memory(
                                          base64Decode(msg.imagemBase64!),
                                          fit: BoxFit.cover,
                                        ),
                                        isUser ? msg.modoUsado : 'NORMAL',
                                      ),
                                      if (isUser &&
                                          (msg.modoUsado == 'TÉRMICO' ||
                                              msg.modoUsado == 'RAIO-X'))
                                        Positioned(
                                          bottom: 6,
                                          right: 6,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Colors.black87,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'SIMULAÇÃO HUD: ${msg.modoUsado}',
                                              style: const TextStyle(
                                                color: Color(0xFF00E5FF),
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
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
                          ),
                        ),
                      );
                    },
                  ),
          ),

          // Pré-visualização da Imagem Selecionada com Filtro HUD ao Vivo
          if (_imagemSelecionadaBytes != null)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF091B2E),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF00E5FF)),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: _aplicarFiltroVisual(
                      Image.memory(
                        _imagemSelecionadaBytes!,
                        width: 64,
                        height: 64,
                        fit: BoxFit.cover,
                      ),
                      _modoCamera,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'IMAGEM PRONTA // MODO $_modoCamera',
                          style: const TextStyle(
                            color: Color(0xFF00E5FF),
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _modoCamera == 'TÉRMICO' || _modoCamera == 'RAIO-X'
                              ? 'Filtro visual HUD aplicado (simulação).'
                              : 'Digite ou fale o que deseja analisar.',
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: () {
                      setState(() {
                        _imagemSelecionadaBytes = null;
                        _imagemSelecionadaBase64 = null;
                      });
                    },
                  ),
                ],
              ),
            ),

          // Faixa de Modos de Câmera / Visão (único controle junto da conversa)
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            color: const Color(0xFF050E1A),
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _chipModoCamera('NORMAL', Icons.visibility),
                _chipModoCamera('TÉRMICO', Icons.thermostat),
                _chipModoCamera('RAIO-X', Icons.grid_on),
                _chipModoCamera('MEDIR', Icons.straighten),
                _chipModoCamera('ESPECULAR', Icons.architecture),
              ],
            ),
          ),

          // Barra Inferior: Câmera + Caixa de Texto + Microfone
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
            decoration: const BoxDecoration(
              color: Color(0xFF06111F),
              border: Border(
                top: BorderSide(color: Color(0xFF0E2942), width: 1),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Câmera / Galeria',
                    icon: const Icon(Icons.camera_alt,
                        color: Color(0xFF00E5FF), size: 26),
                    onPressed: _abrirSeletorOrigemImagem,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _textoController,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: _modoCamera == 'MEDIR'
                            ? 'Ex: Meça largura, altura e volume...'
                            : (_modoCamera == 'ESPECULAR'
                                ? 'Ex: Coloque uma TV de 65" na parede...'
                                : 'Digite ou fale com a B.E.L.I.N.H.A...'),
                        hintStyle: const TextStyle(
                            color: Colors.white38, fontSize: 13),
                        filled: true,
                        fillColor: const Color(0xFF0A1B2E),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onSubmitted: (val) {
                        if (val.trim().isNotEmpty ||
                            _imagemSelecionadaBase64 != null) {
                          _textoController.clear();
                          _enviarParaBelinha(texto: val);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'Enviar',
                    icon: const Icon(Icons.send, color: Color(0xFF00E5FF)),
                    onPressed: () {
                      final val = _textoController.text;
                      if (val.trim().isNotEmpty ||
                          _imagemSelecionadaBase64 != null) {
                        _textoController.clear();
                        _enviarParaBelinha(texto: val);
                      }
                    },
                  ),
                  GestureDetector(
                    onTap: () {
                      if (_ouvindoComando) {
                        _pararEscutaManual();
                      } else {
                        _iniciarEscutaComandoDireto();
                      }
                    },
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _ouvindoComando
                            ? const Color(0xFF00FF88).withOpacity(0.25)
                            : const Color(0xFF00E5FF).withOpacity(0.18),
                        border: Border.all(
                          color: _ouvindoComando
                              ? const Color(0xFF00FF88)
                              : const Color(0xFF00E5FF),
                          width: 2,
                        ),
                      ),
                      child: Icon(
                        _ouvindoComando ? Icons.stop : Icons.mic,
                        color: _ouvindoComando
                            ? const Color(0xFF00FF88)
                            : const Color(0xFF00E5FF),
                        size: 22,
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

  Widget _chipModoCamera(String modo, IconData icone) {
    final ativo = _modoCamera == modo;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: ChoiceChip(
        avatar: Icon(
          icone,
          size: 14,
          color: ativo ? Colors.black : const Color(0xFF00E5FF),
        ),
        label: Text(
          modo,
          style: TextStyle(
            color: ativo ? Colors.black : const Color(0xFF00E5FF),
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
        selected: ativo,
        selectedColor: const Color(0xFF00E5FF),
        backgroundColor: const Color(0xFF0A1B2E),
        side: BorderSide(
          color: ativo ? const Color(0xFF00E5FF) : const Color(0xFF153759),
        ),
        onSelected: (selecionado) {
          setState(() {
            _modoCamera = selecionado ? modo : 'NORMAL';
            _statusTexto = 'MODO $_modoCamera ATIVADO';
          });
        },
      ),
    );
  }
}

class _ReatorMiniPainter extends CustomPainter {
  final double progresso;
  final Color cor;
  final bool ativo;

  _ReatorMiniPainter({
    required this.progresso,
    required this.cor,
    required this.ativo,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final centro = Offset(size.width / 2, size.height / 2);
    final raio = size.width / 2;

    final paintAnel = Paint()
      ..color = cor.withOpacity(0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    canvas.drawCircle(centro, raio - 2, paintAnel);

    final paintArco = Paint()
      ..color = cor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    final angulo = progresso * 2 * math.pi;
    canvas.drawArc(
      Rect.fromCircle(center: centro, radius: raio - 5),
      angulo,
      math.pi * 1.1,
      false,
      paintArco,
    );

    final paintNucleo = Paint()
      ..color = cor.withOpacity(ativo ? 0.9 : 0.45)
      ..style = PaintingStyle.fill;

    canvas.drawCircle(centro, ativo ? 7 : 5, paintNucleo);
  }

  @override
  bool shouldRepaint(covariant _ReatorMiniPainter oldDelegate) => true;
}
