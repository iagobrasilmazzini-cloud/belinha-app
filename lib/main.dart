import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

const String backendUrl = 'https://belinha-cerebro.onrender.com';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();
  runApp(const BelinhaApp());
}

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

class ChatMessage {
  final String id;
  final String sender;
  final String text;
  final String? localImagePath;
  final String? base64Image;
  final String mode;
  final DateTime timestamp;

  ChatMessage({
    required this.id,
    required this.sender,
    required this.text,
    this.localImagePath,
    this.base64Image,
    this.mode = 'NORMAL',
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'sender': sender,
        'text': text,
        'localImagePath': localImagePath,
        'base64Image': base64Image,
        'mode': mode,
        'timestamp': timestamp.toIso8601String(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
        sender: json['sender'] ?? 'belinha',
        text: json['text'] ?? '',
        localImagePath: json['localImagePath'],
        base64Image: json['base64Image'],
        mode: json['mode'] ?? 'NORMAL',
        timestamp: DateTime.tryParse(json['timestamp'] ?? '') ?? DateTime.now(),
      );
}

class ChatSession {
  final String id;
  String title;
  DateTime updatedAt;
  List<ChatMessage> messages;

  ChatSession({
    required this.id,
    required this.title,
    required this.updatedAt,
    required this.messages,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'updatedAt': updatedAt.toIso8601String(),
        'messages': messages.map((m) => m.toJson()).toList(),
      };

  factory ChatSession.fromJson(Map<String, dynamic> json) => ChatSession(
        id: json['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
        title: json['title'] ?? 'Nova Conversa',
        updatedAt: DateTime.tryParse(json['updatedAt'] ?? '') ?? DateTime.now(),
        messages: (json['messages'] as List<dynamic>? ?? [])
            .map((e) => ChatMessage.fromJson(e as Map<String, dynamic>))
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
        scaffoldBackgroundColor: const Color(0xFF050A14),
        primaryColor: const Color(0xFF00E5FF),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFF00B8D4),
          surface: Color(0xFF0B1526),
        ),
      ),
      home: const WithForegroundTask(child: BelinhaHomeScreen()),
    );
  }
}

class BelinhaHomeScreen extends StatefulWidget {
  const BelinhaHomeScreen({super.key});

  @override
  State<BelinhaHomeScreen> createState() => _BelinhaHomeScreenState();
}

class _BelinhaHomeScreenState extends State<BelinhaHomeScreen>
    with SingleTickerProviderStateMixin {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  late AnimationController _pulseController;

  bool _speechReady = false;
  bool _isListening = false;
  bool _isWakeListening = false;
  bool _isThinking = false;
  bool _isSpeaking = false;

  bool _voiceOutputEnabled = true;
  bool _wakeWordEnabled = false;
  bool _backgroundModeEnabled = false;
  double _speechRate = 0.52;
  String _userCity = 'Taubaté';

  String _cameraMode = 'NORMAL';
  File? _pendingImage;
  String _liveTranscript = '';
  String _statusLabel = 'ONLINE // PRONTA';

  List<ChatSession> _sessions = [];
  late ChatSession _currentSession;
  Timer? _wakeWatchdog;

  static const List<double> _thermalMatrix = <double>[
    0.2, 0.5, 0.1, 0.0, 20.0,
    -0.4, 1.3, 0.2, 0.0, -30.0,
    1.5, -0.8, -0.4, 0.0, 10.0,
    0.0, 0.0, 0.0, 1.0, 0.0,
  ];

  static const List<double> _xrayMatrix = <double>[
    -0.8, -0.8, -0.8, 0.0, 235.0,
    -0.6, -0.6, -0.6, 0.0, 245.0,
    -0.3, -0.3, -0.3, 0.0, 255.0,
    0.0, 0.0, 0.0, 1.0, 0.0,
  ];

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _currentSession = ChatSession(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: 'Sessão Atual',
      updatedAt: DateTime.now(),
      messages: [],
    );
    _sessions.add(_currentSession);

    _initAll();
  }

  Future<void> _initAll() async {
    await _loadSessionsFromDisk();
    await _initTts();
    await _initSpeech();
    _initForegroundTask();
    await _fetchStartupBriefing();
  }

  File get _storageFile {
    return File('${Directory.systemTemp.path}/belinha_sessions_v16.json');
  }

  Future<void> _loadSessionsFromDisk() async {
    try {
      final f = _storageFile;
      if (await f.exists()) {
        final raw = await f.readAsString();
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        setState(() {
          _voiceOutputEnabled = decoded['voiceOutputEnabled'] ?? true;
          _wakeWordEnabled = decoded['wakeWordEnabled'] ?? false;
          _speechRate = (decoded['speechRate'] ?? 0.52).toDouble();
          _userCity = decoded['userCity'] ?? 'Taubaté';
          final list = (decoded['sessions'] as List<dynamic>? ?? [])
              .map((e) => ChatSession.fromJson(e as Map<String, dynamic>))
              .toList();
          if (list.isNotEmpty) {
            _sessions = list;
            _currentSession = _sessions.first;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _saveSessionsToDisk() async {
    try {
      final payload = {
        'voiceOutputEnabled': _voiceOutputEnabled,
        'wakeWordEnabled': _wakeWordEnabled,
        'speechRate': _speechRate,
        'userCity': _userCity,
        'sessions': _sessions.take(25).map((s) => s.toJson()).toList(),
      };
      await _storageFile.writeAsString(jsonEncode(payload));
    } catch (_) {}
  }

  Future<void> _initTts() async {
    try {
      await _tts.setLanguage('pt-BR');
      await _tts.setSpeechRate(_speechRate);
      await _tts.setPitch(1.05);
      _tts.setStartHandler(() {
        if (mounted) {
          setState(() {
            _isSpeaking = true;
            _statusLabel = 'FALANDO...';
          });
        }
      });
      _tts.setCompletionHandler(() {
        if (mounted) {
          setState(() {
            _isSpeaking = false;
            _statusLabel = 'ONLINE // PRONTA';
          });
          if (_wakeWordEnabled) _startWakeLoop();
        }
      });
      _tts.setCancelHandler(() {
        if (mounted) {
          setState(() {
            _isSpeaking = false;
            _statusLabel = 'ONLINE // PRONTA';
          });
        }
      });
    } catch (_) {}
  }

  Future<void> _initSpeech() async {
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        await Permission.microphone.request();
      }
      _speechReady = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'notListening' || status == 'done') {
            setState(() {
              _isListening = false;
              _isWakeListening = false;
            });
          }
        },
        onError: (_) {
          if (!mounted) return;
          setState(() {
            _isListening = false;
            _isWakeListening = false;
          });
        },
      );
      if (_wakeWordEnabled && _speechReady) {
        _startWakeLoop();
      }
    } catch (_) {}
  }

  void _initForegroundTask() {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'belinha_bg_channel',
        channelName: 'B.E.L.I.N.H.A Escuta Ativa',
        channelDescription: 'Mantém a B.E.L.I.N.H.A ativa em segundo plano.',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: true,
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

  Future<void> _toggleBackgroundMode(bool enable) async {
    setState(() => _backgroundModeEnabled = enable);
    if (enable) {
      if (Platform.isAndroid) {
        await Permission.notification.request();
        await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      }
      await FlutterForegroundTask.startService(
        serviceId: 256,
        notificationTitle: 'B.E.L.I.N.H.A // Online',
        notificationText: 'Sistema ativo em segundo plano.',
        callback: startCallback,
      );
    } else {
      await FlutterForegroundTask.stopService();
    }
  }

  void _startWakeLoop() {
    _wakeWatchdog?.cancel();
    if (!_wakeWordEnabled || !_speechReady) return;
    _wakeWatchdog = Timer.periodic(const Duration(milliseconds: 1500), (_) async {
      if (!_wakeWordEnabled || _isListening || _isThinking || _isSpeaking) return;
      if (!_speech.isListening) {
        try {
          setState(() => _isWakeListening = true);
          await _speech.listen(
            localeId: 'pt_BR',
            listenFor: const Duration(seconds: 15),
            pauseFor: const Duration(seconds: 3),
            partialResults: true,
            onResult: (res) {
              final heard = res.recognizedWords.toLowerCase();
              if (heard.contains('belinha')) {
                _wakeWatchdog?.cancel();
                _speech.stop();
                setState(() {
                  _isWakeListening = false;
                  _liveTranscript = '';
                });
                final cleaned = heard
                    .replaceAll(RegExp(r'(ei|oi|hey|e|ai)?\s*belinha[,.!?]*'), '')
                    .trim();
                if (cleaned.isNotEmpty && res.finalResult) {
                  _sendMessage(cleaned);
                } else {
                  _startDirectListening();
                }
              }
            },
          );
        } catch (_) {}
      }
    });
  }

  Future<void> _startDirectListening() async {
    if (!_speechReady) {
      await _initSpeech();
    }
    if (_isSpeaking) {
      await _tts.stop();
    }
    _wakeWatchdog?.cancel();
    if (_speech.isListening) {
      await _speech.stop();
      await Future.delayed(const Duration(milliseconds: 220));
    }

    setState(() {
      _isListening = true;
      _isWakeListening = false;
      _liveTranscript = '';
      _statusLabel = 'OUVINDO VOCÊ...';
    });

    await _speech.listen(
      localeId: 'pt_BR',
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 4),
      partialResults: true,
      onResult: (result) {
        if (!mounted) return;
        setState(() {
          _liveTranscript = result.recognizedWords;
        });
        if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
          final textToSend = result.recognizedWords.trim();
          setState(() {
            _isListening = false;
            _liveTranscript = '';
          });
          _sendMessage(textToSend);
        }
      },
    );
  }

  Future<void> _stopListening() async {
    await _speech.stop();
    setState(() {
      _isListening = false;
      _statusLabel = 'ONLINE // PRONTA';
    });
    if (_wakeWordEnabled) _startWakeLoop();
  }

  Future<void> _speak(String text) async {
    if (!_voiceOutputEnabled) return;
    final clean = text
        .replaceAll(RegExp(r'[*#_`>]'), '')
        .replaceAll(RegExp(r'https?://\S+'), '')
        .trim();
    if (clean.isEmpty) return;
    await _tts.setSpeechRate(_speechRate);
    await _tts.speak(clean);
  }

  Future<void> _fetchStartupBriefing() async {
    setState(() {
      _isThinking = true;
      _statusLabel = 'SINCRONIZANDO CLIMA E NOTÍCIAS...';
    });
    try {
      final response = await http
          .post(
            Uri.parse('$backendUrl/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mensagem': 'app_aberto',
              'cidade': _userCity,
              'modo': 'NORMAL',
            }),
          )
          .timeout(const Duration(seconds: 45));

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final reply = (data['resposta'] ?? '').toString().trim();
        if (reply.isNotEmpty && mounted) {
          _appendMessage(ChatMessage(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            sender: 'belinha',
            text: reply,
            timestamp: DateTime.now(),
          ));
          await _speak(reply);
        }
      }
    } catch (_) {
      if (mounted) {
        _appendMessage(ChatMessage(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          sender: 'belinha',
          text: 'Sistemas online, Senhor. Aguardando suas instruções.',
          timestamp: DateTime.now(),
        ));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isThinking = false;
          _statusLabel = 'ONLINE // PRONTA';
        });
      }
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? picked = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        imageQuality: 85,
      );
      if (picked != null && mounted) {
        setState(() {
          _pendingImage = File(picked.path);
        });
      }
    } catch (_) {}
  }

  void _appendMessage(ChatMessage msg) {
    setState(() {
      _currentSession.messages.add(msg);
      _currentSession.updatedAt = DateTime.now();
      if (_currentSession.title == 'Sessão Atual' ||
          _currentSession.title == 'Nova Conversa') {
        if (msg.sender == 'user' && msg.text.isNotEmpty) {
          _currentSession.title = msg.text.length > 28
              ? '${msg.text.substring(0, 28)}...'
              : msg.text;
        }
      }
    });
    _saveSessionsToDisk();
    Future.delayed(const Duration(milliseconds: 120), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _sendMessage([String? overrideText]) async {
    final rawText = (overrideText ?? _textController.text).trim();
    final imageFile = _pendingImage;
    if (rawText.isEmpty && imageFile == null) return;

    _textController.clear();
    setState(() {
      _pendingImage = null;
      _isThinking = true;
      _statusLabel = 'PROCESSANDO...';
    });

    final displayPrompt = rawText.isNotEmpty
        ? rawText
        : 'Analisar imagem no modo $_cameraMode';

    _appendMessage(ChatMessage(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      sender: 'user',
      text: displayPrompt,
      localImagePath: imageFile?.path,
      mode: _cameraMode,
      timestamp: DateTime.now(),
    ));

    try {
      String? imgBase64;
      if (imageFile != null && await imageFile.exists()) {
        final bytes = await imageFile.readAsBytes();
        imgBase64 = base64Encode(bytes);
      }

      final response = await http
          .post(
            Uri.parse('$backendUrl/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mensagem': displayPrompt,
              'cidade': _userCity,
              'modo': _cameraMode,
              'imagem_base64': imgBase64,
            }),
          )
          .timeout(const Duration(seconds: 75));

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final reply = (data['resposta'] ?? 'Sem resposta do servidor.').toString();
        final generatedImg = data['imagem_gerada_base64']?.toString();

        _appendMessage(ChatMessage(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          sender: 'belinha',
          text: reply,
          base64Image: (generatedImg != null && generatedImg.isNotEmpty)
              ? generatedImg
              : null,
          mode: _cameraMode,
          timestamp: DateTime.now(),
        ));

        await _speak(reply);
      } else {
        _appendMessage(ChatMessage(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          sender: 'belinha',
          text: 'Erro de comunicação (${response.statusCode}), Senhor.',
          timestamp: DateTime.now(),
        ));
      }
    } catch (e) {
      _appendMessage(ChatMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        sender: 'belinha',
        text: 'O servidor demorou a responder. Tente novamente em instantes.',
        timestamp: DateTime.now(),
      ));
    } finally {
      if (mounted) {
        setState(() {
          _isThinking = false;
          _statusLabel = 'ONLINE // PRONTA';
        });
      }
    }
  }

  void _createNewSession() {
    final fresh = ChatSession(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: 'Nova Conversa',
      updatedAt: DateTime.now(),
      messages: [],
    );
    setState(() {
      _sessions.insert(0, fresh);
      _currentSession = fresh;
    });
    _saveSessionsToDisk();
    Navigator.of(context).pop();
  }

  void _openSettingsSheet() {
    final cityController = TextEditingController(text: _userCity);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0A1324),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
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
                    Row(
                      children: [
                        const Icon(Icons.settings, color: Color(0xFF00E5FF)),
                        const SizedBox(width: 10),
                        const Text(
                          'CONFIGURAÇÕES B.E.L.I.N.H.A',
                          style: TextStyle(
                            color: Color(0xFF00E5FF),
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            letterSpacing: 1.2,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white70),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const Divider(color: Color(0xFF1E3554)),
                    SwitchListTile(
                      activeColor: const Color(0xFF00E5FF),
                      title: const Text('Fala da B.E.L.I.N.H.A (Áudio)'),
                      subtitle: Text(
                        _voiceOutputEnabled
                            ? 'Ativada (fala e escreve)'
                            : 'Desativada (apenas leitura na tela)',
                        style: const TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      value: _voiceOutputEnabled,
                      onChanged: (val) async {
                        if (!val && _isSpeaking) await _tts.stop();
                        setState(() => _voiceOutputEnabled = val);
                        setModalState(() {});
                        _saveSessionsToDisk();
                      },
                    ),
                    SwitchListTile(
                      activeColor: const Color(0xFF00E5FF),
                      title: const Text('Ativação por Voz ("Ei, Belinha")'),
                      subtitle: const Text(
                        'Mantém vigília contínua pelo nome',
                        style: TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      value: _wakeWordEnabled,
                      onChanged: (val) {
                        setState(() => _wakeWordEnabled = val);
                        setModalState(() {});
                        if (val) {
                          _startWakeLoop();
                        } else {
                          _wakeWatchdog?.cancel();
                          _speech.stop();
                        }
                        _saveSessionsToDisk();
                      },
                    ),
                    SwitchListTile(
                      activeColor: const Color(0xFF00E5FF),
                      title: const Text('Serviço em Segundo Plano'),
                      subtitle: const Text(
                        'Mantém o sistema ativo com tela apagada',
                        style: TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      value: _backgroundModeEnabled,
                      onChanged: (val) async {
                        await _toggleBackgroundMode(val);
                        setModalState(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Velocidade da Voz',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                    Slider(
                      activeColor: const Color(0xFF00E5FF),
                      min: 0.3,
                      max: 0.8,
                      value: _speechRate,
                      onChanged: (val) {
                        setState(() => _speechRate = val);
                        setModalState(() {});
                        _tts.setSpeechRate(val);
                        _saveSessionsToDisk();
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: cityController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        labelText: 'Cidade para Clima & Notícias',
                        labelStyle: const TextStyle(color: Color(0xFF00E5FF)),
                        enabledBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF1E3554)),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderSide: const BorderSide(color: Color(0xFF00E5FF)),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.check, color: Color(0xFF00E5FF)),
                          onPressed: () {
                            if (cityController.text.trim().isNotEmpty) {
                              setState(() => _userCity = cityController.text.trim());
                              _saveSessionsToDisk();
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.redAccent,
                          side: const BorderSide(color: Colors.redAccent),
                        ),
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Limpar Histórico Local'),
                        onPressed: () {
                          setState(() {
                            _sessions.clear();
                            _currentSession = ChatSession(
                              id: DateTime.now().millisecondsSinceEpoch.toString(),
                              title: 'Sessão Atual',
                              updatedAt: DateTime.now(),
                              messages: [],
                            );
                            _sessions.add(_currentSession);
                          });
                          _saveSessionsToDisk();
                          Navigator.pop(ctx);
                        },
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

  Widget _applyHudFilter(Widget imageWidget, String mode) {
    if (mode == 'TÉRMICO') {
      return Stack(
        children: [
          ColorFiltered(
            colorFilter: const ColorFilter.matrix(_thermalMatrix),
            child: imageWidget,
          ),
          Positioned(
            top: 6,
            left: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              color: Colors.black87,
              child: const Text(
                'HUD TÉRMICO // IRONBOW',
                style: TextStyle(color: Colors.orangeAccent, fontSize: 10),
              ),
            ),
          ),
        ],
      );
    } else if (mode == 'RAIO-X') {
      return Stack(
        children: [
          ColorFiltered(
            colorFilter: const ColorFilter.matrix(_xrayMatrix),
            child: imageWidget,
          ),
          Positioned(
            top: 6,
            left: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              color: Colors.black87,
              child: const Text(
                'HUD RAIO-X // ESTRUTURAL',
                style: TextStyle(color: Color(0xFF00E5FF), fontSize: 10),
              ),
            ),
          ),
        ],
      );
    }
    return imageWidget;
  }

  Widget _buildModeChip(String label, IconData icon, Color accent) {
    final selected = _cameraMode == label;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        avatar: Icon(icon, size: 15, color: selected ? Colors.black : accent),
        label: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: selected ? Colors.black : Colors.white,
          ),
        ),
        selected: selected,
        selectedColor: accent,
        backgroundColor: const Color(0xFF0E1B30),
        side: BorderSide(color: selected ? accent : const Color(0xFF1F385C)),
        onSelected: (_) {
          setState(() {
            _cameraMode = (selected && label != 'NORMAL') ? 'NORMAL' : label;
          });
        },
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage msg) {
    final isUser = msg.sender == 'user';
    Uint8List? decodedBytes;
    if (msg.base64Image != null) {
      try {
        decodedBytes = base64Decode(msg.base64Image!);
      } catch (_) {}
    }

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
        padding: const EdgeInsets.all(12),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.84,
        ),
        decoration: BoxDecoration(
          color: isUser ? const Color(0xFF0F2B46) : const Color(0xFF0A1424),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isUser
                ? const Color(0xFF00E5FF).withOpacity(0.6)
                : const Color(0xFF1E3A5F),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isUser ? 'VOCÊ' : 'B.E.L.I.N.H.A',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.1,
                    color: isUser ? const Color(0xFF00E5FF) : Colors.cyanAccent,
                  ),
                ),
                if (msg.mode != 'NORMAL') ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFF00E5FF).withOpacity(0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      msg.mode,
                      style: const TextStyle(
                        fontSize: 9,
                        color: Color(0xFF00E5FF),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                InkWell(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: msg.text));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Texto copiado!'),
                        duration: Duration(seconds: 1),
                      ),
                    );
                  },
                  child: const Icon(Icons.copy, size: 14, color: Colors.white38),
                ),
              ],
            ),
            if (msg.localImagePath != null &&
                File(msg.localImagePath!).existsSync()) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: _applyHudFilter(
                  Image.file(
                    File(msg.localImagePath!),
                    height: 190,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                  msg.mode,
                ),
              ),
            ],
            if (decodedBytes != null) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.memory(
                  decodedBytes,
                  height: 220,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
              ),
            ],
            const SizedBox(height: 6),
            SelectableText(
              msg.text,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14.5,
                height: 1.38,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _wakeWatchdog?.cancel();
    _pulseController.dispose();
    _textController.dispose();
    _scrollController.dispose();
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Color coreColor = const Color(0xFF00E5FF);
    if (_isListening) {
      coreColor = Colors.greenAccent;
    } else if (_isThinking) {
      coreColor = Colors.amberAccent;
    } else if (_isSpeaking) {
      coreColor = Colors.cyanAccent;
    }

    return Scaffold(
      drawer: Drawer(
        backgroundColor: const Color(0xFF070E1B),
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
                        'CONVERSAS ANTERIORES',
                        style: TextStyle(
                          color: Color(0xFF00E5FF),
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00E5FF),
                      foregroundColor: Colors.black,
                    ),
                    icon: const Icon(Icons.add),
                    label: const Text(
                      'Nova Conversa',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onPressed: _createNewSession,
                  ),
                ),
              ),
              const Divider(color: Color(0xFF1B304D), height: 24),
              Expanded(
                child: ListView.builder(
                  itemCount: _sessions.length,
                  itemBuilder: (ctx, idx) {
                    final session = _sessions[idx];
                    final active = session.id == _currentSession.id;
                    return ListTile(
                      selected: active,
                      selectedTileColor: const Color(0xFF0E223D),
                      leading: Icon(
                        Icons.chat_bubble_outline,
                        color: active ? const Color(0xFF00E5FF) : Colors.white54,
                        size: 18,
                      ),
                      title: Text(
                        session.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active ? const Color(0xFF00E5FF) : Colors.white,
                          fontSize: 13.5,
                        ),
                      ),
                      subtitle: Text(
                        '${session.messages.length} mensagens',
                        style: const TextStyle(fontSize: 11, color: Colors.white38),
                      ),
                      onTap: () {
                        setState(() => _currentSession = session);
                        Navigator.of(context).pop();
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
        backgroundColor: const Color(0xFF070E1B),
        elevation: 0,
        title: Row(
          children: [
            ScaleTransition(
              scale: Tween(begin: 0.9, end: 1.15).animate(_pulseController),
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: coreColor,
                  boxShadow: [
                    BoxShadow(color: coreColor, blurRadius: 10, spreadRadius: 2),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'B.E.L.I.N.H.A',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 2,
                    color: Color(0xFF00E5FF),
                  ),
                ),
                Text(
                  _statusLabel,
                  style: TextStyle(fontSize: 10, color: coreColor),
                ),
              ],
            ),
          ],
        ),
        actions: [
          if (_isSpeaking)
            IconButton(
              tooltip: 'Parar fala',
              icon: const Icon(Icons.volume_off, color: Colors.orangeAccent),
              onPressed: () => _tts.stop(),
            ),
          IconButton(
            tooltip: 'Configurações',
            icon: const Icon(Icons.settings, color: Color(0xFF00E5FF)),
            onPressed: _openSettingsSheet,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _currentSession.messages.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: coreColor, width: 3),
                            boxShadow: [
                              BoxShadow(
                                color: coreColor.withOpacity(0.35),
                                blurRadius: 24,
                                spreadRadius: 4,
                              ),
                            ],
                          ),
                          child: Icon(Icons.graphic_eq, color: coreColor, size: 42),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Aguardando comando, Senhor.',
                          style: TextStyle(color: Colors.white70, fontSize: 15),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    itemCount: _currentSession.messages.length,
                    itemBuilder: (ctx, index) =>
                        _buildMessageBubble(_currentSession.messages[index]),
                  ),
          ),
          if (_liveTranscript.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: const Color(0xFF0B1C33),
              child: Text(
                'Ouvindo: $_liveTranscript',
                style: const TextStyle(color: Colors.greenAccent, fontSize: 13),
              ),
            ),
          if (_pendingImage != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: const Color(0xFF0A1629),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: _applyHudFilter(
                      Image.file(
                        _pendingImage!,
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                      ),
                      _cameraMode,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Imagem pronta (Modo: $_cameraMode)',
                      style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 13),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: () => setState(() => _pendingImage = null),
                  ),
                ],
              ),
            ),
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color: const Color(0xFF070E1B),
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _buildModeChip('NORMAL', Icons.visibility, const Color(0xFF00E5FF)),
                _buildModeChip('TÉRMICO', Icons.thermostat, Colors.orangeAccent),
                _buildModeChip('RAIO-X', Icons.grid_on, Colors.cyanAccent),
                _buildModeChip('MEDIR', Icons.straighten, Colors.greenAccent),
                _buildModeChip('ESPECULAR', Icons.auto_fix_high, Colors.purpleAccent),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
            color: const Color(0xFF070E1B),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Câmera',
                  icon: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                  onPressed: () => _pickImage(ImageSource.camera),
                ),
                IconButton(
                  tooltip: 'Galeria',
                  icon: const Icon(Icons.photo_library, color: Color(0xFF00E5FF)),
                  onPressed: () => _pickImage(ImageSource.gallery),
                ),
                Expanded(
                  child: TextField(
                    controller: _textController,
                    style: const TextStyle(color: Colors.white),
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendMessage(),
                    decoration: InputDecoration(
                      hintText: 'Comando ou pergunta...',
                      hintStyle: const TextStyle(color: Colors.white38),
                      filled: true,
                      fillColor: const Color(0xFF0E1B30),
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
                IconButton(
                  tooltip: 'Enviar',
                  icon: const Icon(Icons.send, color: Color(0xFF00E5FF)),
                  onPressed: () => _sendMessage(),
                ),
                GestureDetector(
                  onTap: _isListening ? _stopListening : _startDirectListening,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _isListening
                          ? Colors.greenAccent
                          : const Color(0xFF00E5FF),
                    ),
                    child: Icon(
                      _isListening ? Icons.stop : Icons.mic,
                      color: Colors.black,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
