import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:permission_handler/permission_handler.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

const String serverUrl = 'https://belinha-cerebro.onrender.com/conversar';

@pragma('vm:entry-point')
void startCallback() {
  FlutterForegroundTask.setTaskHandler(BelinhaBackgroundHandler());
}

class BelinhaBackgroundHandler extends TaskHandler {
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
        primaryColor: const Color(0xFF00E5FF),
      ),
      home: const BelinhaHomeScreen(),
    );
  }
}

class BelinhaHomeScreen extends StatefulWidget {
  const BelinhaHomeScreen({super.key});

  @override
  State<BelinhaHomeScreen> createState() => _BelinhaHomeScreenState();
}

class _BelinhaHomeScreenState extends State<BelinhaHomeScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();
  final TextEditingController _textController = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  bool _speechDisponivel = false;
  bool _ouvindoComando = false;
  bool _ouvindoVigilia = false;
  bool _vigiliaAtiva = true;
  bool _falaAtiva = true;
  bool _segundoPlanoAtivo = false;
  bool _processando = false;
  bool _falando = false;

  String _statusTexto = 'INICIALIZANDO SISTEMAS...';
  String _ultimaFalaUsuario = '';
  String _respostaBelinha = 'Conectando aos servidores da B.E.L.I.N.H.A...';
  String? _imagemBase64Pendente;

  late AnimationController _pulseController;
  Timer? _monitorVigiliaTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _configurarForegroundTask();
    _inicializarSistemas();
  }

  void _configurarForegroundTask() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'belinha_bg_channel',
        channelName: 'B.E.L.I.N.H.A Escuta Ativa',
        channelDescription: 'Mantém o despertar Ei, Belinha ativo em segundo plano.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(5000),
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  Future<void> _alternarSegundoPlano() async {
    if (!Platform.isAndroid) {
      setState(() {
        _segundoPlanoAtivo = !_segundoPlanoAtivo;
      });
      return;
    }

    if (_segundoPlanoAtivo) {
      await FlutterForegroundTask.stopService();
      setState(() {
        _segundoPlanoAtivo = false;
      });
    } else {
      await Permission.microphone.request();
      await Permission.notification.request();
      if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
        await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      }
      await FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: 'B.E.L.I.N.H.A // ESCUTA ATIVA',
        notificationText: 'Diga "Ei, Belinha" a qualquer momento.',
        callback: startCallback,
      );
      setState(() {
        _segundoPlanoAtivo = true;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _iniciarVigiliaSeNecessario();
    }
  }

  Future<void> _inicializarSistemas() async {
    if (Platform.isAndroid || Platform.isIOS) {
      await Permission.microphone.request();
    }

    await _tts.setLanguage('pt-BR');
    await _tts.setSpeechRate(0.52);
    await _tts.setPitch(1.05);

    _tts.setCompletionHandler(() {
      if (!mounted) return;
      setState(() {
        _falando = false;
        _statusTexto = _vigiliaAtiva
            ? 'VIGÍLIA ATIVA ("EI, BELINHA")'
            : 'AGUARDANDO COMANDO';
      });
      _iniciarVigiliaSeNecessario();
    });

    try {
      _speechDisponivel = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            setState(() {
              _ouvindoComando = false;
              _ouvindoVigilia = false;
            });
            if (!_falando && !_processando) {
              _iniciarVigiliaSeNecessario();
            }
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
    } catch (_) {
      _speechDisponivel = false;
    }

    _monitorVigiliaTimer = Timer.periodic(const Duration(milliseconds: 1400), (_) {
      if (!mounted) return;
      if (_vigiliaAtiva &&
          !_ouvindoComando &&
          !_ouvindoVigilia &&
          !_falando &&
          !_processando) {
        _iniciarVigiliaSeNecessario();
      }
    });

    await _enviarParaServidor('', evento: 'app_aberto');
  }

  Future<void> _iniciarVigiliaSeNecessario() async {
    if (!_vigiliaAtiva ||
        !_speechDisponivel ||
        _ouvindoComando ||
        _ouvindoVigilia ||
        _falando ||
        _processando) {
      return;
    }

    try {
      setState(() {
        _ouvindoVigilia = true;
        _statusTexto = 'VIGÍLIA ATIVA ("EI, BELINHA")';
      });

      await _speech.listen(
        localeId: 'pt_BR',
        listenFor: const Duration(seconds: 30),
        pauseFor: const Duration(seconds: 4),
        listenOptions: stt.SpeechListenOptions(
          partialResults: true,
          cancelOnError: false,
        ),
        onResult: (result) {
          final texto = result.recognizedWords.trim();
          if (texto.isEmpty) return;
          final lower = texto.toLowerCase();

          final gatilhos = [
            'ei belinha',
            'ei, belinha',
            'e belinha',
            'ai belinha',
            'hey belinha',
            'oi belinha',
            'belinha',
          ];

          String? gatilhoEncontrado;
          for (final g in gatilhos) {
            if (lower.contains(g)) {
              gatilhoEncontrado = g;
              break;
            }
          }

          if (gatilhoEncontrado != null) {
            final idx = lower.indexOf(gatilhoEncontrado);
            final comandoApos = texto
                .substring(idx + gatilhoEncontrado.length)
                .replaceAll(RegExp(r'^[,\.\!\?\s]+'), '')
                .trim();

            if (result.finalResult) {
              _aoDespertarPorVoz(comandoApos);
            } else {
              setState(() {
                _statusTexto = 'DESPERTANDO...';
                if (comandoApos.isNotEmpty) {
                  _ultimaFalaUsuario = comandoApos;
                }
              });
            }
          }
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _ouvindoVigilia = false;
        });
      }
    }
  }

  Future<void> _aoDespertarPorVoz(String comandoDireto) async {
    await _speech.stop();
    if (!mounted) return;
    setState(() {
      _ouvindoVigilia = false;
    });

    if (comandoDireto.length >= 3) {
      setState(() {
        _ultimaFalaUsuario = comandoDireto;
      });
      await _enviarParaServidor(comandoDireto);
    } else {
      if (_falaAtiva) {
        setState(() {
          _falando = true;
          _statusTexto = 'POIS NÃO, SENHOR?';
        });
        await _tts.speak('Pois não, Senhor?');
        await Future.delayed(const Duration(milliseconds: 1300));
        await _tts.stop();
      }
      if (!mounted) return;
      setState(() {
        _falando = false;
      });
      await _iniciarEscutaComandoManual();
    }
  }

  Future<void> _iniciarEscutaComandoManual() async {
    if (_falando) {
      await _tts.stop();
      setState(() => _falando = false);
    }

    if (_ouvindoVigilia || _speech.isListening) {
      await _speech.stop();
      setState(() => _ouvindoVigilia = false);
      await Future.delayed(const Duration(milliseconds: 250));
    }

    if (!_speechDisponivel) {
      _speechDisponivel = await _speech.initialize();
    }
    if (!_speechDisponivel) {
      setState(() {
        _statusTexto = 'MICROFONE INDISPONÍVEL';
      });
      return;
    }

    setState(() {
      _ouvindoComando = true;
      _ultimaFalaUsuario = '';
      _statusTexto = 'ESCUTANDO COMANDO...';
    });

    String acumulado = '';

    await _speech.listen(
      localeId: 'pt_BR',
      listenFor: const Duration(seconds: 35),
      pauseFor: const Duration(seconds: 4),
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        cancelOnError: false,
      ),
      onResult: (result) {
        if (!mounted) return;
        final texto = result.recognizedWords.trim();
        if (texto.isNotEmpty) {
          acumulado = texto;
          setState(() {
            _ultimaFalaUsuario = texto;
          });
        }
        if (result.finalResult && acumulado.isNotEmpty) {
          setState(() {
            _ouvindoComando = false;
          });
          _enviarParaServidor(acumulado);
        }
      },
    );
  }

  Future<void> _pararEscutaManualEEnviar() async {
    await _speech.stop();
    setState(() {
      _ouvindoComando = false;
    });
    if (_ultimaFalaUsuario.trim().isNotEmpty) {
      _enviarParaServidor(_ultimaFalaUsuario.trim());
    } else {
      _iniciarVigiliaSeNecessario();
    }
  }

  Future<void> _selecionarImagem() async {
    ImageSource? origem;
    if (Platform.isAndroid || Platform.isIOS) {
      origem = await showModalBottomSheet<ImageSource>(
        context: context,
        backgroundColor: const Color(0xFF0A1626),
        builder: (ctx) => SafeArea(
          child: Wrap(
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                title: const Text('Tirar foto com a câmera'),
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library, color: Color(0xFF00E5FF)),
                title: const Text('Escolher da galeria'),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
            ],
          ),
        ),
      );
    } else {
      origem = ImageSource.gallery;
    }

    if (origem == null) return;

    final XFile? arquivo = await _picker.pickImage(
      source: origem,
      maxWidth: 1024,
      imageQuality: 80,
    );
    if (arquivo == null) return;

    final bytes = await arquivo.readAsBytes();
    setState(() {
      _imagemBase64Pendente = base64Encode(bytes);
      _statusTexto = 'IMAGEM ANEXADA // PRONTA PARA ENVIO';
    });
  }

  Future<void> _enviarParaServidor(String texto, {String evento = 'conversa'}) async {
    if (_processando) return;
    final imgParaEnviar = _imagemBase64Pendente;

    if (evento != 'app_aberto' && texto.trim().isEmpty && imgParaEnviar == null) {
      return;
    }

    if (_ouvindoVigilia || _ouvindoComando || _speech.isListening) {
      await _speech.stop();
    }

    setState(() {
      _processando = true;
      _ouvindoVigilia = false;
      _ouvindoComando = false;
      _imagemBase64Pendente = null;
      _statusTexto = 'PROCESSANDO NÚCLEO...';
    });

    try {
      final resp = await http
          .post(
            Uri.parse(serverUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'texto': texto,
              'evento': evento,
              'imagem_base64': imgParaEnviar,
            }),
          )
          .timeout(const Duration(seconds: 60));

      if (resp.statusCode == 200) {
        final dados = jsonDecode(utf8.decode(resp.bodyBytes));
        final resposta = (dados['resposta'] ?? 'Sem resposta do servidor.').toString();

        setState(() {
          _respostaBelinha = resposta;
          _processando = false;
        });

        if (_falaAtiva) {
          setState(() {
            _falando = true;
            _statusTexto = 'TRANSMITINDO RESPOSTA...';
          });
          await _tts.speak(resposta);
        } else {
          setState(() {
            _falando = false;
            _statusTexto = _vigiliaAtiva
                ? 'VIGÍLIA ATIVA ("EI, BELINHA")'
                : 'MODO LEITURA SILENCIOSO';
          });
          _iniciarVigiliaSeNecessario();
        }
      } else {
        setState(() {
          _processando = false;
          _respostaBelinha = 'Senhor, o servidor retornou erro ${resp.statusCode}.';
          _statusTexto = 'FALHA DE CONEXÃO';
        });
        _iniciarVigiliaSeNecessario();
      }
    } catch (e) {
      setState(() {
        _processando = false;
        _respostaBelinha = 'Senhor, não consegui alcançar o servidor. Verifique a conexão.';
        _statusTexto = 'OFFLINE';
      });
      _iniciarVigiliaSeNecessario();
    }
  }

  void _enviarTextoDigitado() {
    final txt = _textController.text.trim();
    if (txt.isEmpty && _imagemBase64Pendente == null) return;
    _textController.clear();
    setState(() {
      _ultimaFalaUsuario = txt.isNotEmpty ? txt : 'Analisar imagem anexada';
    });
    _enviarParaServidor(txt);
  }

  void _alternarFala() async {
    final novoEstado = !_falaAtiva;
    if (!novoEstado && _falando) {
      await _tts.stop();
    }
    setState(() {
      _falaAtiva = novoEstado;
      if (!novoEstado) {
        _falando = false;
        _statusTexto = 'MODO LEITURA (VOZ OFF)';
      } else {
        _statusTexto = _vigiliaAtiva
            ? 'VIGÍLIA ATIVA ("EI, BELINHA")'
            : 'VOZ ATIVADA';
      }
    });
    if (!novoEstado) {
      _iniciarVigiliaSeNecessario();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _monitorVigiliaTimer?.cancel();
    _pulseController.dispose();
    _tts.stop();
    _speech.stop();
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color corNucleo = _ouvindoComando
        ? const Color(0xFF00FF88)
        : _falando
            ? const Color(0xFF00E5FF)
            : _processando
                ? const Color(0xFFFFB300)
                : const Color(0xFF0091EA);

    return WithForegroundTask(
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'B.E.L.I.N.H.A // OS',
                          style: TextStyle(
                            color: Color(0xFF00E5FF),
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.8,
                            fontSize: 13,
                          ),
                        ),
                        Wrap(
                          spacing: 6,
                          children: [
                            GestureDetector(
                              onTap: _alternarFala,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: _falaAtiva
                                      ? const Color(0xFF00E5FF).withValues(alpha: 0.16)
                                      : Colors.redAccent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: _falaAtiva
                                        ? const Color(0xFF00E5FF)
                                        : Colors.redAccent,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _falaAtiva ? Icons.volume_up : Icons.volume_off,
                                      size: 13,
                                      color: _falaAtiva
                                          ? const Color(0xFF00E5FF)
                                          : Colors.redAccent,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      _falaAtiva ? 'VOZ: ON' : 'SÓ LER',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: _falaAtiva
                                            ? const Color(0xFF00E5FF)
                                            : Colors.redAccent,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            GestureDetector(
                              onTap: () {
                                setState(() {
                                  _vigiliaAtiva = !_vigiliaAtiva;
                                });
                                if (_vigiliaAtiva) {
                                  _iniciarVigiliaSeNecessario();
                                } else {
                                  _speech.stop();
                                  setState(() {
                                    _ouvindoVigilia = false;
                                    _statusTexto = 'VIGÍLIA PAUSADA';
                                  });
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: _vigiliaAtiva
                                      ? const Color(0xFF00FF88).withValues(alpha: 0.15)
                                      : Colors.white10,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: _vigiliaAtiva
                                        ? const Color(0xFF00FF88)
                                        : Colors.white24,
                                  ),
                                ),
                                child: Text(
                                  _vigiliaAtiva ? 'EI, BELINHA: ON' : 'EI, BELINHA: OFF',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: _vigiliaAtiva
                                        ? const Color(0xFF00FF88)
                                        : Colors.white54,
                                  ),
                                ),
                              ),
                            ),
                            if (Platform.isAndroid)
                              GestureDetector(
                                onTap: _alternarSegundoPlano,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: _segundoPlanoAtivo
                                        ? const Color(0xFFFFB300).withValues(alpha: 0.18)
                                        : Colors.white10,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: _segundoPlanoAtivo
                                          ? const Color(0xFFFFB300)
                                          : Colors.white24,
                                    ),
                                  ),
                                  child: Text(
                                    _segundoPlanoAtivo ? '2º PLANO: ON' : '2º PLANO: OFF',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: _segundoPlanoAtivo
                                          ? const Color(0xFFFFB300)
                                          : Colors.white54,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _statusTexto,
                      style: TextStyle(
                        color: corNucleo,
                        fontSize: 11,
                        letterSpacing: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedBuilder(
                      animation: _pulseController,
                      builder: (context, child) {
                        final scale = 1.0 + (_pulseController.value * 0.08);
                        return Transform.scale(
                          scale: scale,
                          child: Container(
                            width: 140,
                            height: 140,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: corNucleo, width: 3),
                              boxShadow: [
                                BoxShadow(
                                  color: corNucleo.withValues(alpha: 0.45),
                                  blurRadius: 28,
                                  spreadRadius: 4,
                                ),
                              ],
                              gradient: RadialGradient(
                                colors: [
                                  corNucleo.withValues(alpha: 0.35),
                                  const Color(0xFF040B14),
                                ],
                              ),
                            ),
                            child: Center(
                              child: Icon(
                                _ouvindoComando
                                    ? Icons.graphic_eq
                                    : Icons.blur_circular,
                                color: corNucleo,
                                size: 54,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 16),
                    if (_ultimaFalaUsuario.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          'Senhor: "$_ultimaFalaUsuario"',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xFF00FF88),
                            fontSize: 13,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: Container(
                        width: double.infinity,
                        margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFF081424),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: const Color(0xFF00E5FF).withValues(alpha: 0.25),
                          ),
                        ),
                        child: SingleChildScrollView(
                          child: Text(
                            _respostaBelinha,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_imagemBase64Pendente != null)
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B1E34),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF00E5FF)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.image, color: Color(0xFF00E5FF), size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Imagem anexada pronta para análise',
                          style: TextStyle(fontSize: 12, color: Colors.white),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, size: 16, color: Colors.redAccent),
                        onPressed: () => setState(() => _imagemBase64Pendente = null),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 14),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: _selecionarImagem,
                      icon: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                      tooltip: 'Câmera ou Galeria',
                    ),
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        onSubmitted: (_) => _enviarTextoDigitado(),
                        decoration: InputDecoration(
                          hintText: 'Envie ou fale sua pergunta...',
                          hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                          filled: true,
                          fillColor: const Color(0xFF0A192F),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: _ouvindoComando
                          ? _pararEscutaManualEEnviar
                          : _iniciarEscutaComandoManual,
                      child: CircleAvatar(
                        radius: 22,
                        backgroundColor: _ouvindoComando
                            ? const Color(0xFF00FF88)
                            : const Color(0xFF00E5FF).withValues(alpha: 0.2),
                        child: Icon(
                          _ouvindoComando ? Icons.stop : Icons.mic,
                          color: _ouvindoComando ? Colors.black : const Color(0xFF00E5FF),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: _enviarTextoDigitado,
                      child: const CircleAvatar(
                        radius: 22,
                        backgroundColor: Color(0xFF00E5FF),
                        child: Icon(Icons.send, color: Colors.black, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
