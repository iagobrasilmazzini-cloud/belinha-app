import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

const String _backendUrl = 'https://belinha-cerebro.onrender.com/conversar';

@pragma('vm:entry-point')
void startCallback() {
  FlutterForegroundTask.setTaskHandler(BelinhaBackgroundHandler());
}

class BelinhaBackgroundHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {
    FlutterForegroundTask.sendDataToMain({'tick': timestamp.millisecondsSinceEpoch});
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) {
    if (id == 'btn_parar') {
      FlutterForegroundTask.stopService();
      FlutterForegroundTask.sendDataToMain({'action': 'stopped'});
    }
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && Platform.isAndroid) {
    FlutterForegroundTask.initCommunicationPort();
  }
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
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  final TextEditingController _textController = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  bool _speechInicializado = false;
  bool _estaOuvindoComando = false;
  bool _estaEmVigilia = false;
  bool _vigiliaAtiva = true;
  bool _vozAtiva = true;
  bool _segundoPlanoAtivo = false;
  bool _estaProcessando = false;
  bool _estaFalando = false;
  bool _aguardandoComandoPosWake = false;

  String _statusTexto = 'INICIALIZANDO SISTEMAS...';
  String _ultimaFalaUsuario = '';
  String _respostaBelinha = 'Sistemas online, Senhor.';
  String? _imagemBase64;
  Uint8List? _imagemBytes;

  Timer? _monitorVigiliaTimer;
  late AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    if (!kIsWeb && Platform.isAndroid) {
      _configurarForegroundTask();
      FlutterForegroundTask.addTaskDataCallback(_onReceiveTaskData);
    }

    _iniciarSistemas();
  }

  void _configurarForegroundTask() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'belinha_vigilia_channel',
        channelName: 'B.E.L.I.N.H.A Escuta Ativa',
        channelDescription: 'Mantém a B.E.L.I.N.H.A ativa com a tela apagada.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(3000),
        autoRunOnBoot: false,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );
  }

  void _onReceiveTaskData(Object data) {
    if (data is Map) {
      if (data['action'] == 'stopped' && mounted) {
        setState(() {
          _segundoPlanoAtivo = false;
        });
      } else if (data['tick'] != null) {
        if (_vigiliaAtiva &&
            !_estaOuvindoComando &&
            !_estaProcessando &&
            !_estaFalando &&
            !_speech.isListening) {
          _iniciarEscutaVigilia();
        }
      }
    }
  }

  Future<void> _alternarSegundoPlano() async {
    if (kIsWeb || !Platform.isAndroid) {
      setState(() {
        _segundoPlanoAtivo = !_segundoPlanoAtivo;
        _vigiliaAtiva = true;
      });
      if (_segundoPlanoAtivo) {
        _iniciarEscutaVigilia();
      }
      return;
    }

    if (_segundoPlanoAtivo) {
      await FlutterForegroundTask.stopService();
      setState(() {
        _segundoPlanoAtivo = false;
      });
    } else {
      final notifPerm = await FlutterForegroundTask.checkNotificationPermission();
      if (notifPerm != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
        await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      }

      await FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: 'B.E.L.I.N.H.A // ONLINE',
        notificationText: 'Aguardando comando "Ei, Belinha"...',
        notificationButtons: [
          const NotificationButton(id: 'btn_parar', text: 'Desativar'),
        ],
        callback: startCallback,
      );

      setState(() {
        _segundoPlanoAtivo = true;
        _vigiliaAtiva = true;
      });
      _iniciarEscutaVigilia();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_segundoPlanoAtivo &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive ||
            state == AppLifecycleState.hidden)) {
      if (!_estaOuvindoComando && !_estaProcessando && !_estaFalando) {
        _iniciarEscutaVigilia();
      }
    }
  }

  Future<void> _iniciarSistemas() async {
    await Permission.microphone.request();

    await _tts.setLanguage('pt-BR');
    await _tts.setSpeechRate(0.52);
    await _tts.setPitch(1.05);

    _tts.setCompletionHandler(() {
      if (!mounted) return;
      final eraWake = _aguardandoComandoPosWake;
      setState(() {
        _estaFalando = false;
        _statusTexto = eraWake
            ? 'OUVINDO SEU COMANDO...'
            : (_vigiliaAtiva ? 'VIGÍLIA ATIVA ("EI, BELINHA")' : 'AGUARDANDO COMANDO');
      });

      if (eraWake) {
        _aguardandoComandoPosWake = false;
        Future.delayed(const Duration(milliseconds: 250), () {
          if (mounted) _abrirMicrofoneComandoDireto();
        });
      } else if (_vigiliaAtiva) {
        Future.delayed(const Duration(milliseconds: 350), () {
          if (mounted) _iniciarEscutaVigilia();
        });
      }
    });

    _speechInicializado = await _speech.initialize(
      onStatus: (status) {
        if (!mounted) return;
        if (status == 'done' || status == 'notListening') {
          if (_estaOuvindoComando) {
            setState(() {
              _estaOuvindoComando = false;
              if (!_estaProcessando && !_estaFalando) {
                _statusTexto = _vigiliaAtiva
                    ? 'VIGÍLIA ATIVA ("EI, BELINHA")'
                    : 'AGUARDANDO COMANDO';
              }
            });
            if (_vigiliaAtiva && !_estaProcessando && !_estaFalando) {
              Future.delayed(const Duration(milliseconds: 400), () {
                if (mounted) _iniciarEscutaVigilia();
              });
            }
          } else if (_estaEmVigilia) {
            setState(() => _estaEmVigilia = false);
            if (_vigiliaAtiva && !_estaProcessando && !_estaFalando) {
              Future.delayed(const Duration(milliseconds: 450), () {
                if (mounted) _iniciarEscutaVigilia();
              });
            }
          }
        }
      },
      onError: (err) {
        if (!mounted) return;
        setState(() {
          _estaOuvindoComando = false;
          _estaEmVigilia = false;
        });
        if (_vigiliaAtiva && !_estaProcessando && !_estaFalando) {
          Future.delayed(const Duration(milliseconds: 800), () {
            if (mounted) _iniciarEscutaVigilia();
          });
        }
      },
    );

    _monitorVigiliaTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted) return;
      if (_vigiliaAtiva &&
          !_estaOuvindoComando &&
          !_estaEmVigilia &&
          !_estaProcessando &&
          !_estaFalando &&
          !_speech.isListening) {
        _iniciarEscutaVigilia();
      }
    });

    await _enviarAoCerebro('', evento: 'app_aberto');
  }

  Future<void> _falar(String texto) async {
    if (texto.trim().isEmpty) return;

    if (!_vozAtiva) {
      await _tts.stop();
      final eraWake = _aguardandoComandoPosWake;
      setState(() {
        _estaFalando = false;
        _statusTexto = eraWake
            ? 'OUVINDO SEU COMANDO...'
            : (_vigiliaAtiva ? 'VIGÍLIA ATIVA ("EI, BELINHA")' : 'MODO SILENCIOSO');
      });
      if (eraWake) {
        _aguardandoComandoPosWake = false;
        Future.delayed(const Duration(milliseconds: 200), () {
          if (mounted) _abrirMicrofoneComandoDireto();
        });
      } else if (_vigiliaAtiva) {
        Future.delayed(const Duration(milliseconds: 300), () {
          if (mounted) _iniciarEscutaVigilia();
        });
      }
      return;
    }

    if (_speech.isListening) {
      await _speech.stop();
    }
    setState(() {
      _estaFalando = true;
      _estaEmVigilia = false;
      _estaOuvindoComando = false;
      _statusTexto = 'B.E.L.I.N.H.A FALANDO...';
    });
    await _tts.speak(texto);
  }

  Future<void> _alternarVoz() async {
    setState(() {
      _vozAtiva = !_vozAtiva;
    });
    if (!_vozAtiva && _estaFalando) {
      await _tts.stop();
      setState(() {
        _estaFalando = false;
        _statusTexto = _vigiliaAtiva ? 'VIGÍLIA ATIVA ("EI, BELINHA")' : 'MODO SILENCIOSO';
      });
      if (_vigiliaAtiva) {
        _iniciarEscutaVigilia();
      }
    }
  }

  String _extrairComandoAposWakeWord(String texto) {
    final regex = RegExp(
      r'^(?:ei|hey|oi|ai|e)?\s*belinha[\s,.:;!?-]*',
      caseSensitive: false,
    );
    return texto.replaceFirst(regex, '').trim();
  }

  bool _contemWakeWord(String texto) {
    final lower = texto.toLowerCase();
    return lower.contains('belinha') ||
        lower.contains('ei belinha') ||
        lower.contains('e belinha') ||
        lower.contains('hey belinha') ||
        lower.contains('ai belinha');
  }

  Future<void> _iniciarEscutaVigilia() async {
    if (!_speechInicializado ||
        !_vigiliaAtiva ||
        _estaOuvindoComando ||
        _estaProcessando ||
        _estaFalando ||
        _speech.isListening) {
      return;
    }

    setState(() {
      _estaEmVigilia = true;
      _statusTexto = 'VIGÍLIA ATIVA ("EI, BELINHA")';
    });

    try {
      await _speech.listen(
        localeId: 'pt_BR',
        listenFor: const Duration(seconds: 30),
        pauseFor: const Duration(seconds: 3),
        partialResults: true,
        cancelOnError: false,
        onResult: (result) async {
          if (!mounted || !_estaEmVigilia) return;
          final falado = result.recognizedWords.trim();
          if (falado.isEmpty) return;

          if (_contemWakeWord(falado)) {
            final comando = _extrairComandoAposWakeWord(falado);

            if (comando.isNotEmpty) {
              setState(() {
                _ultimaFalaUsuario = comando;
                _statusTexto = 'OUVINDO: $comando';
              });

              if (result.finalResult) {
                await _speech.stop();
                setState(() {
                  _estaEmVigilia = false;
                });
                await _enviarAoCerebro(comando);
              }
            } else if (result.finalResult) {
              // Usuário disse apenas "Ei Belinha" e pausou:
              // Agora abre o microfone principal para ouvir a pergunta!
              await _speech.stop();
              setState(() {
                _estaEmVigilia = false;
                _aguardandoComandoPosWake = true;
                _respostaBelinha = 'Pois não, Senhor?';
              });
              await _falar('Pois não, Senhor?');
            } else {
              setState(() {
                _statusTexto = 'EI, BELINHA DETECTADO...';
              });
            }
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _estaEmVigilia = false);
    }
  }

  Future<void> _abrirMicrofoneComandoDireto() async {
    if (_estaFalando) {
      await _tts.stop();
      setState(() => _estaFalando = false);
    }

    if (_speech.isListening || _estaEmVigilia) {
      await _speech.stop();
      setState(() => _estaEmVigilia = false);
      await Future.delayed(const Duration(milliseconds: 250));
    }

    if (!_speechInicializado) {
      final status = await Permission.microphone.request();
      if (!status.isGranted) return;
      _speechInicializado = await _speech.initialize();
    }

    if (!_speechInicializado) return;

    setState(() {
      _estaOuvindoComando = true;
      _ultimaFalaUsuario = '';
      _statusTexto = 'ESCUTANDO SEU COMANDO...';
    });

    await _speech.listen(
      localeId: 'pt_BR',
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 4),
      partialResults: true,
      onResult: (result) async {
        if (!mounted) return;
        final texto = result.recognizedWords.trim();
        setState(() {
          _ultimaFalaUsuario = texto;
        });

        if (result.finalResult) {
          await _speech.stop();
          setState(() {
            _estaOuvindoComando = false;
          });
          if (texto.isNotEmpty) {
            await _enviarAoCerebro(texto);
          } else if (_vigiliaAtiva) {
            _iniciarEscutaVigilia();
          }
        }
      },
    );
  }

  Future<void> _alternarVigilia() async {
    setState(() {
      _vigiliaAtiva = !_vigiliaAtiva;
    });
    if (!_vigiliaAtiva && _estaEmVigilia) {
      await _speech.stop();
      setState(() {
        _estaEmVigilia = false;
        _statusTexto = 'AGUARDANDO COMANDO';
      });
    } else if (_vigiliaAtiva) {
      _iniciarEscutaVigilia();
    }
  }

  Future<void> _selecionarImagem(ImageSource source) async {
    try {
      final XFile? foto = await _picker.pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 80,
      );
      if (foto == null) return;
      final bytes = await foto.readAsBytes();
      setState(() {
        _imagemBytes = bytes;
        _imagemBase64 = base64Encode(bytes);
      });
    } catch (_) {}
  }

  void _mostrarOpcoesImagem() {
    if (kIsWeb || Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      _selecionarImagem(ImageSource.gallery);
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0A192F),
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
              title: const Text('Tirar foto com a câmera', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _selecionarImagem(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library, color: Color(0xFF00E5FF)),
              title: const Text('Escolher da galeria', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _selecionarImagem(ImageSource.gallery);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _enviarAoCerebro(String texto, {String evento = 'conversa'}) async {
    final textoLimpo = texto.trim();
    if (evento == 'conversa' && textoLimpo.isEmpty && _imagemBase64 == null) {
      return;
    }

    if (_speech.isListening) {
      await _speech.stop();
    }

    final imgParaEnviar = _imagemBase64;
    setState(() {
      _estaProcessando = true;
      _estaOuvindoComando = false;
      _estaEmVigilia = false;
      _statusTexto = 'PROCESSANDO NO NÚCLEO...';
      if (textoLimpo.isNotEmpty) {
        _ultimaFalaUsuario = textoLimpo;
      }
      _textController.clear();
      _imagemBase64 = null;
      _imagemBytes = null;
    });

    try {
      final response = await http
          .post(
            Uri.parse(_backendUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'texto': textoLimpo,
              'evento': evento,
              'imagem_base64': imgParaEnviar,
            }),
          )
          .timeout(const Duration(seconds: 55));

      if (response.statusCode == 200) {
        final dados = jsonDecode(utf8.decode(response.bodyBytes));
        final resposta = (dados['resposta'] ?? '').toString();
        setState(() {
          _respostaBelinha = resposta;
          _estaProcessando = false;
        });
        await _falar(resposta);
      } else {
        setState(() {
          _respostaBelinha = 'Senhor, o núcleo retornou erro ${response.statusCode}.';
          _estaProcessando = false;
        });
        await _falar(_respostaBelinha);
      }
    } catch (_) {
      setState(() {
        _respostaBelinha = 'Senhor, não consegui conectar ao servidor no momento.';
        _estaProcessando = false;
      });
      await _falar(_respostaBelinha);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _monitorVigiliaTimer?.cancel();
    _pulseController.dispose();
    _textController.dispose();
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  Widget _buildPillButton({
    required IconData icon,
    required String label,
    required bool ativo,
    required VoidCallback onTap,
    Color corAtiva = const Color(0xFF00E5FF),
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: ativo ? corAtiva.withOpacity(0.16) : Colors.white10,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: ativo ? corAtiva : Colors.white24,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: ativo ? corAtiva : Colors.white54),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: ativo ? corAtiva : Colors.white54,
                fontSize: 10,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Color corNucleo = _estaOuvindoComando
        ? const Color(0xFF00FF88)
        : (_estaProcessando
            ? const Color(0xFFFFB300)
            : (_estaFalando
                ? const Color(0xFF00E5FF)
                : const Color(0xFF0091EA)));

    return WithForegroundTask(
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              // Barra Superior com Controles Rápidos
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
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
                        // Botão Ligar / Desligar Fala (Modo Leitura Silenciosa)
                        _buildPillButton(
                          icon: _vozAtiva ? Icons.volume_up : Icons.volume_off,
                          label: _vozAtiva ? 'VOZ: ON' : 'VOZ: OFF (SÓ LER)',
                          ativo: _vozAtiva,
                          corAtiva: const Color(0xFF00E5FF),
                          onTap: _alternarVoz,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Botão Ativação "Ei, Belinha"
                        _buildPillButton(
                          icon: _vigiliaAtiva ? Icons.hearing : Icons.hearing_disabled,
                          label: _vigiliaAtiva ? 'EI, BELINHA: ON' : 'EI, BELINHA: OFF',
                          ativo: _vigiliaAtiva,
                          corAtiva: const Color(0xFF00FF88),
                          onTap: _alternarVigilia,
                        ),
                        // Botão Segundo Plano / Tela Apagada
                        _buildPillButton(
                          icon: _segundoPlanoAtivo ? Icons.phonelink_lock : Icons.lock_open,
                          label: _segundoPlanoAtivo ? '2º PLANO: ON' : '2º PLANO: OFF',
                          ativo: _segundoPlanoAtivo,
                          corAtiva: const Color(0xFFFFB300),
                          onTap: _alternarSegundoPlano,
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 4),
              Text(
                _statusTexto,
                style: TextStyle(
                  color: corNucleo,
                  fontSize: 11,
                  letterSpacing: 1.5,
                  fontWeight: FontWeight.w600,
                ),
              ),

              // Núcleo Jarvis Central
              Expanded(
                flex: 4,
                child: Center(
                  child: GestureDetector(
                    onTap: _abrirMicrofoneComandoDireto,
                    child: AnimatedBuilder(
                      animation: _pulseController,
                      builder: (context, child) {
                        final double escala = 1.0 + (_pulseController.value * 0.08);
                        return Transform.scale(
                          scale: escala,
                          child: Container(
                            width: 155,
                            height: 155,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: corNucleo, width: 3),
                              boxShadow: [
                                BoxShadow(
                                  color: corNucleo.withOpacity(0.45),
                                  blurRadius: 28,
                                  spreadRadius: 4,
                                ),
                              ],
                              gradient: RadialGradient(
                                colors: [
                                  corNucleo.withOpacity(0.32),
                                  const Color(0xFF040B14),
                                ],
                              ),
                            ),
                            child: Center(
                              child: Icon(
                                _estaOuvindoComando ? Icons.mic : Icons.graphic_eq,
                                color: corNucleo,
                                size: 48,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),

              // Área de Leitura da Resposta
              Expanded(
                flex: 4,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF091526),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: const Color(0xFF00E5FF).withOpacity(0.25),
                    ),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_ultimaFalaUsuario.isNotEmpty) ...[
                          Text(
                            'Senhor: $_ultimaFalaUsuario',
                            style: const TextStyle(
                              color: Color(0xFF00FF88),
                              fontSize: 13,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                        SelectableText(
                          _respostaBelinha,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Pré-visualização de Imagem
              if (_imagemBytes != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          _imagemBytes!,
                          width: 54,
                          height: 54,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Imagem pronta para análise',
                          style: TextStyle(color: Color(0xFF00E5FF), fontSize: 12),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.redAccent),
                        onPressed: () => setState(() {
                          _imagemBytes = null;
                          _imagemBase64 = null;
                        }),
                      ),
                    ],
                  ),
                ),

              // Barra Inferior (Câmera + Texto + Microfone)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: _mostrarOpcoesImagem,
                      icon: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                      tooltip: 'Enviar foto ou imagem',
                    ),
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        style: const TextStyle(color: Colors.white),
                        onSubmitted: (val) => _enviarAoCerebro(val),
                        decoration: InputDecoration(
                          hintText: 'Digite ou fale com a Belinha...',
                          hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                          filled: true,
                          fillColor: const Color(0xFF0A192F),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide(color: const Color(0xFF00E5FF).withOpacity(0.4)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide(color: const Color(0xFF00E5FF).withOpacity(0.3)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      onPressed: () => _enviarAoCerebro(_textController.text),
                      icon: const Icon(Icons.send, color: Color(0xFF00E5FF)),
                    ),
                    GestureDetector(
                      onTap: _abrirMicrofoneComandoDireto,
                      child: CircleAvatar(
                        radius: 22,
                        backgroundColor: _estaOuvindoComando
                            ? const Color(0xFF00FF88)
                            : const Color(0xFF00E5FF),
                        child: Icon(
                          _estaOuvindoComando ? Icons.stop : Icons.mic,
                          color: const Color(0xFF040B14),
                        ),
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
