import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
    ),
  );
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
      home: const BelinhaHomeScreen(),
    );
  }
}

class ChatMessage {
  final String role;
  final String text;
  final String timestamp;
  final String? imageBase64;
  final String? generatedImageBase64;
  final String mode;

  ChatMessage({
    required this.role,
    required this.text,
    required this.timestamp,
    this.imageBase64,
    this.generatedImageBase64,
    this.mode = 'NORMAL',
  });

  Map<String, dynamic> toJson() => {
        'role': role,
        'text': text,
        'timestamp': timestamp,
        'imageBase64': imageBase64,
        'generatedImageBase64': generatedImageBase64,
        'mode': mode,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        role: json['role'] ?? 'assistant',
        text: json['text'] ?? '',
        timestamp: json['timestamp'] ?? '',
        imageBase64: json['imageBase64'],
        generatedImageBase64: json['generatedImageBase64'],
        mode: json['mode'] ?? 'NORMAL',
      );
}

class ChatSession {
  final String id;
  String title;
  final String createdAt;
  final List<ChatMessage> messages;

  ChatSession({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.messages,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'createdAt': createdAt,
        'messages': messages.map((m) => m.toJson()).toList(),
      };

  factory ChatSession.fromJson(Map<String, dynamic> json) => ChatSession(
        id: json['id'] ?? '',
        title: json['title'] ?? 'Nova Conversa',
        createdAt: json['createdAt'] ?? '',
        messages: (json['messages'] as List<dynamic>? ?? [])
            .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class BelinhaHomeScreen extends StatefulWidget {
  const BelinhaHomeScreen({super.key});

  @override
  State<BelinhaHomeScreen> createState() => _BelinhaHomeScreenState();
}

class _BelinhaHomeScreenState extends State<BelinhaHomeScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final String _baseUrl = 'https://belinha-cerebro.onrender.com';

  final FlutterTts _flutterTts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  late AnimationController _pulseController;

  List<ChatSession> _sessions = [];
  late ChatSession _currentSession;

  bool _isLoading = false;
  bool _isListening = false;
  bool _isSpeaking = false;
  bool _speechAvailable = false;

  // Configuracoes
  bool _ttsEnabled = true;
  bool _wakeWordEnabled = true;
  bool _keepAliveEnabled = true;
  double _speechRate = 0.52;
  String _cityName = 'Taubate';

  // Modos visuais
  String _cameraMode = 'NORMAL';
  String? _pendingImageBase64;
  String _statusLabel = 'SISTEMA ONLINE';

  Timer? _wakeWatchdogTimer;
  Timer? _keepAliveTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);

    _currentSession = _createEmptySession();
    _bootstrapApp();
  }

  ChatSession _createEmptySession() {
    final now = DateTime.now();
    final id = now.millisecondsSinceEpoch.toString();
    final formatted =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    return ChatSession(
      id: id,
      title: 'Conversa $formatted',
      createdAt: formatted,
      messages: [],
    );
  }

  Future<void> _bootstrapApp() async {
    await _loadPreferencesAndSessions();
    await _initTts();
    await _initSpeech();
    _startKeepAliveTimer();
    _startWakeWordWatchdog();
    await _fetchStartupBriefingIfChanged();
  }

  Future<void> _loadPreferencesAndSessions() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _ttsEnabled = prefs.getBool('tts_enabled') ?? true;
      _wakeWordEnabled = prefs.getBool('wake_word_enabled') ?? true;
      _keepAliveEnabled = prefs.getBool('keep_alive_enabled') ?? true;
      _speechRate = prefs.getDouble('speech_rate') ?? 0.52;
      _cityName = prefs.getString('city_name') ?? 'Taubate';

      final rawSessions = prefs.getStringList('chat_sessions') ?? [];
      _sessions = rawSessions
          .map((item) => ChatSession.fromJson(jsonDecode(item)))
          .toList();

      // Abre sempre em uma nova conversa limpa
      _currentSession = _createEmptySession();
      _sessions.insert(0, _currentSession);
    });
    await _saveSessions();
  }

  Future<void> _savePreferences() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('tts_enabled', _ttsEnabled);
    await prefs.setBool('wake_word_enabled', _wakeWordEnabled);
    await prefs.setBool('keep_alive_enabled', _keepAliveEnabled);
    await prefs.setDouble('speech_rate', _speechRate);
    await prefs.setString('city_name', _cityName);
  }

  Future<void> _saveSessions() async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = _sessions.take(30).toList();
    final encoded = trimmed.map((s) => jsonEncode(s.toJson())).toList();
    await prefs.setStringList('chat_sessions', encoded);
  }

  Future<void> _initTts() async {
    await _flutterTts.setLanguage('pt-BR');
    await _flutterTts.setSpeechRate(_speechRate);
    await _flutterTts.setPitch(1.05);

    _flutterTts.setStartHandler(() {
      if (mounted) {
        setState(() {
          _isSpeaking = true;
          _statusLabel = 'TRANSMITINDO VOZ';
        });
      }
    });

    _flutterTts.setCompletionHandler(() {
      if (mounted) {
        setState(() {
          _isSpeaking = false;
          _statusLabel = _wakeWordEnabled ? 'ESCUTANDO "EI, BELINHA"' : 'SISTEMA ONLINE';
        });
        if (_wakeWordEnabled && !_isListening && !_isLoading) {
          _startPassiveListening();
        }
      }
    });

    _flutterTts.setErrorHandler((msg) {
      if (mounted) {
        setState(() {
          _isSpeaking = false;
          _statusLabel = 'SISTEMA ONLINE';
        });
      }
    });
  }

  Future<void> _initSpeech() async {
    try {
      _speechAvailable = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            setState(() => _isListening = false);
            if (_wakeWordEnabled && !_isSpeaking && !_isLoading) {
              Future.delayed(const Duration(milliseconds: 500), () {
                if (mounted && _wakeWordEnabled && !_isSpeaking && !_isLoading) {
                  _startPassiveListening();
                }
              });
            }
          }
        },
        onError: (err) {
          if (!mounted) return;
          setState(() => _isListening = false);
        },
      );
      if (_speechAvailable && _wakeWordEnabled) {
        _startPassiveListening();
      }
    } catch (_) {
      _speechAvailable = false;
    }
  }

  void _startKeepAliveTimer() {
    _keepAliveTimer?.cancel();
    _keepAliveTimer = Timer.periodic(const Duration(minutes: 4), (_) async {
      if (!_keepAliveEnabled) return;
      try {
        await http.get(Uri.parse('$_baseUrl/')).timeout(const Duration(seconds: 15));
      } catch (_) {}
    });
  }

  void _startWakeWordWatchdog() {
    _wakeWatchdogTimer?.cancel();
    _wakeWatchdogTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted) return;
      if (_wakeWordEnabled &&
          _speechAvailable &&
          !_isListening &&
          !_isSpeaking &&
          !_isLoading) {
        _startPassiveListening();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _wakeWordEnabled &&
        _speechAvailable &&
        !_isListening &&
        !_isSpeaking) {
      _startPassiveListening();
    }
  }

  Future<void> _startPassiveListening() async {
    if (!_speechAvailable || _isListening || _isSpeaking || _isLoading) return;
    try {
      setState(() {
        _isListening = true;
        _statusLabel = 'ESCUTANDO "EI, BELINHA"';
      });
      await _speech.listen(
        localeId: 'pt_BR',
        listenMode: stt.ListenMode.dictation,
        partialResults: true,
        cancelOnError: false,
        onResult: (result) {
          final heard = result.recognizedWords.trim();
          if (heard.isEmpty) return;

          final lower = heard.toLowerCase();
          final hasWakeWord = lower.contains('belinha') ||
              lower.contains('ei belinha') ||
              lower.contains('ei, belinha') ||
              lower.contains('oi belinha');

          if (result.finalResult) {
            setState(() => _isListening = false);
            if (!_wakeWordEnabled) {
              _sendMessage(heard);
            } else if (hasWakeWord) {
              String cleaned = heard
                  .replaceAll(
                      RegExp(r'^(ei|oi|olá|ola)[,\s]*belinha[,\s]*',
                          caseSensitive: false),
                      '')
                  .trim();
              if (cleaned.isEmpty) {
                _speakText('Pois não, Senhor. Estou ouvindo.');
              } else {
                _sendMessage(cleaned);
              }
            }
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _isListening = false);
    }
  }

  Future<void> _manualMicTap() async {
    if (_isSpeaking) {
      await _flutterTts.stop();
      setState(() => _isSpeaking = false);
    }
    if (_isListening) {
      await _speech.stop();
      setState(() {
        _isListening = false;
        _statusLabel = 'SISTEMA ONLINE';
      });
      return;
    }
    if (!_speechAvailable) {
      await _initSpeech();
    }
    if (!_speechAvailable) return;

    setState(() {
      _isListening = true;
      _statusLabel = 'OUVINDO COMANDO DIRETO...';
    });

    await _speech.listen(
      localeId: 'pt_BR',
      listenMode: stt.ListenMode.confirmation,
      partialResults: false,
      onResult: (result) {
        final heard = result.recognizedWords.trim();
        setState(() {
          _isListening = false;
          _statusLabel = 'SISTEMA ONLINE';
        });
        if (heard.isNotEmpty) {
          _sendMessage(heard);
        }
      },
    );
  }

  Future<void> _speakText(String rawText) async {
    if (!_ttsEnabled || rawText.trim().isEmpty) return;
    final clean = rawText
        .replaceAll(RegExp(r'[*#`_~]'), '')
        .replaceAll(RegExp(r'https?://\S+'), '')
        .trim();
    if (clean.isEmpty) return;

    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
    }
    await _flutterTts.setSpeechRate(_speechRate);
    await _flutterTts.speak(clean);
  }

  String _computeBriefingSignature(String text) {
    final normalized = text
        .toLowerCase()
        .replaceAll(RegExp(r'\d+°c'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return normalized.hashCode.toString();
  }

  Future<void> _fetchStartupBriefingIfChanged({bool forceSpeak = false}) async {
    setState(() {
      _isLoading = true;
      _statusLabel = 'SINCRONIZANDO CLIMA E NOTÍCIAS...';
    });

    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mensagem': '__APP_ABERTO__',
              'cidade': _cityName,
              'modo': 'NORMAL',
            }),
          )
          .timeout(const Duration(seconds: 65));

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final reply = (data['resposta'] ?? '').toString().trim();

        if (reply.isNotEmpty) {
          final prefs = await SharedPreferences.getInstance();
          final lastHash = prefs.getString('ultimo_briefing_hash') ?? '';
          final newHash = _computeBriefingSignature(reply);

          final bool changed = forceSpeak || (lastHash != newHash);

          if (changed) {
            await prefs.setString('ultimo_briefing_hash', newHash);
            _appendMessage(ChatMessage(
              role: 'assistant',
              text: reply,
              timestamp: _nowTime(),
            ));
            await _speakText(reply);
          } else {
            _appendMessage(ChatMessage(
              role: 'assistant',
              text: 'Pronta para os seus comandos, Senhor. (Nenhuma novidade nas manchetes desde o último acesso.)',
              timestamp: _nowTime(),
            ));
          }
        }
      }
    } catch (_) {
      if (mounted) {
        _appendMessage(ChatMessage(
          role: 'assistant',
          text: 'Sistemas prontos, Senhor. Aguardando suas instruções.',
          timestamp: _nowTime(),
        ));
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _statusLabel = _wakeWordEnabled ? 'ESCUTANDO "EI, BELINHA"' : 'SISTEMA ONLINE';
        });
      }
    }
  }

  String _nowTime() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  void _appendMessage(ChatMessage msg) {
    setState(() {
      _currentSession.messages.add(msg);
      if (_currentSession.messages.length == 1 && msg.role == 'user') {
        final preview = msg.text.trim();
        if (preview.isNotEmpty) {
          _currentSession.title =
              preview.length > 28 ? '${preview.substring(0, 28)}...' : preview;
        }
      }
    });
    _saveSessions();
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

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? picked = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await File(picked.path).readAsBytes();
      setState(() {
        _pendingImageBase64 = base64Encode(bytes);
      });
    } catch (_) {}
  }

  Future<void> _sendMessage([String? overrideText]) async {
    final text = (overrideText ?? _textController.text).trim();
    final imageToSend = _pendingImageBase64;
    final activeMode = _cameraMode;

    if (text.isEmpty && imageToSend == null) return;

    if (overrideText == null) {
      _textController.clear();
    }

    setState(() {
      _pendingImageBase64 = null;
      _isLoading = true;
      _statusLabel = 'PROCESSANDO...';
    });

    final displayPrompt = text.isNotEmpty
        ? text
        : (activeMode == 'MEDIR'
            ? 'Calcule as medidas, área e volume deste objeto/ambiente.'
            : activeMode == 'TERMICO'
                ? 'Aplicar visão térmica.'
                : activeMode == 'RAIOX'
                    ? 'Aplicar visão raio-x.'
                    : activeMode == 'ESPECULAR'
                        ? 'Fazer especulação visual nesta imagem.'
                        : 'Analise esta imagem.');

    _appendMessage(ChatMessage(
      role: 'user',
      text: displayPrompt,
      timestamp: _nowTime(),
      imageBase64: imageToSend,
      mode: activeMode,
    ));

    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mensagem': displayPrompt,
              'imagem_base64': imageToSend,
              'modo': activeMode,
              'cidade': _cityName,
            }),
          )
          .timeout(const Duration(seconds: 75));

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final reply = (data['resposta'] ?? 'Sem resposta do servidor.').toString();
        final genImg = data['imagem_gerada']?.toString();

        _appendMessage(ChatMessage(
          role: 'assistant',
          text: reply,
          timestamp: _nowTime(),
          generatedImageBase64: (genImg != null && genImg.isNotEmpty) ? genImg : null,
          mode: activeMode,
        ));
        await _speakText(reply);
      } else {
        _appendMessage(ChatMessage(
          role: 'assistant',
          text: 'Erro de comunicação com o servidor (${response.statusCode}).',
          timestamp: _nowTime(),
        ));
      }
    } catch (e) {
      _appendMessage(ChatMessage(
        role: 'assistant',
        text: 'Tempo limite atingido ao contatar o servidor. Tente novamente.',
        timestamp: _nowTime(),
      ));
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _statusLabel = _wakeWordEnabled ? 'ESCUTANDO "EI, BELINHA"' : 'SISTEMA ONLINE';
        });
      }
    }
  }

  void _startNewConversation() {
    setState(() {
      _currentSession = _createEmptySession();
      _sessions.insert(0, _currentSession);
      _pendingImageBase64 = null;
    });
    _saveSessions();
    Navigator.of(context).pop();
  }

  void _selectSession(ChatSession session) {
    setState(() {
      _currentSession = session;
      _pendingImageBase64 = null;
    });
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pulseController.dispose();
    _wakeWatchdogTimer?.cancel();
    _keepAliveTimer?.cancel();
    _flutterTts.stop();
    _speech.stop();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A1220),
        elevation: 0,
        leading: Builder(
          builder: (ctx) => IconButton(
            icon: const Icon(Icons.menu, color: Color(0xFF00E5FF)),
            tooltip: 'Conversas Anteriores',
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          ),
        ),
        title: Row(
          children: [
            AnimatedBuilder(
              animation: _pulseController,
              builder: (_, __) => Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _isSpeaking
                      ? const Color(0xFFFF9100)
                      : _isListening
                          ? const Color(0xFF00E676)
                          : const Color(0xFF00E5FF),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF00E5FF)
                          .withOpacity(0.4 + 0.4 * _pulseController.value),
                      blurRadius: 10,
                      spreadRadius: 2,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'B.E.L.I.N.H.A',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 2.0,
                      color: Color(0xFF00E5FF),
                    ),
                  ),
                  Text(
                    _statusLabel,
                    style: const TextStyle(
                      fontSize: 10,
                      color: Colors.white60,
                      letterSpacing: 1.0,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFF00E5FF)),
            tooltip: 'Atualizar Clima e Notícias',
            onPressed: _isLoading
                ? null
                : () => _fetchStartupBriefingIfChanged(forceSpeak: true),
          ),
          Builder(
            builder: (ctx) => IconButton(
              icon: const Icon(Icons.settings, color: Color(0xFF00E5FF)),
              tooltip: 'Configurações',
              onPressed: () => Scaffold.of(ctx).openEndDrawer(),
            ),
          ),
        ],
      ),
      drawer: _buildLeftHistoryDrawer(),
      endDrawer: _buildRightSettingsDrawer(),
      body: Column(
        children: [
          Expanded(
            child: _currentSession.messages.isEmpty
                ? _buildEmptyReactorView()
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    itemCount: _currentSession.messages.length,
                    itemBuilder: (context, index) {
                      return _buildMessageBubble(_currentSession.messages[index]);
                    },
                  ),
          ),
          if (_isLoading)
            const LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: Color(0xFF0D1626),
              valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF00E5FF)),
            ),
          if (_pendingImageBase64 != null) _buildPendingImagePreview(),
          _buildCameraModesBar(),
          _buildInputBar(),
        ],
      ),
    );
  }

  Widget _buildEmptyReactorView() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedBuilder(
            animation: _pulseController,
            builder: (_, __) => Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: const Color(0xFF00E5FF),
                  width: 2.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF00E5FF)
                        .withOpacity(0.2 + 0.3 * _pulseController.value),
                    blurRadius: 28,
                    spreadRadius: 6,
                  ),
                ],
                gradient: const RadialGradient(
                  colors: [
                    Color(0xFF004D61),
                    Color(0xFF060B14),
                  ],
                ),
              ),
              child: const Center(
                child: Icon(
                  Icons.graphic_eq,
                  size: 48,
                  color: Color(0xFF00E5FF),
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'B.E.L.I.N.H.A PRONTA',
            style: TextStyle(
              color: Color(0xFF00E5FF),
              fontWeight: FontWeight.bold,
              letterSpacing: 2.2,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Diga "Ei, Belinha", digite ou envie uma foto',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage msg) {
    final isUser = msg.role == 'user';
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(12),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.84,
        ),
        decoration: BoxDecoration(
          color: isUser ? const Color(0xFF102A43) : const Color(0xFF0D1626),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isUser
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
                  isUser ? 'SENHOR' : 'B.E.L.I.N.H.A',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                    color: isUser
                        ? const Color(0xFF00E5FF)
                        : const Color(0xFF64FFDA),
                  ),
                ),
                if (msg.mode != 'NORMAL') ...[
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: const Color(0xFF00E5FF).withOpacity(0.18),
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
                Text(
                  msg.timestamp,
                  style: const TextStyle(fontSize: 10, color: Colors.white38),
                ),
              ],
            ),
            if (msg.imageBase64 != null) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.memory(
                  base64Decode(msg.imageBase64!),
                  fit: BoxFit.cover,
                ),
              ),
            ],
            if (msg.text.isNotEmpty) ...[
              const SizedBox(height: 8),
              SelectableText(
                msg.text,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  height: 1.38,
                ),
              ),
            ],
            if (msg.generatedImageBase64 != null) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.memory(
                  base64Decode(msg.generatedImageBase64!),
                  fit: BoxFit.cover,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPendingImagePreview() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: const Color(0xFF0A1220),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(
              base64Decode(_pendingImageBase64!),
              width: 54,
              height: 54,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Imagem pronta para análise (Modo: $_cameraMode)',
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, color: Colors.redAccent),
            onPressed: () => setState(() => _pendingImageBase64 = null),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraModesBar() {
    final modes = [
      {'id': 'NORMAL', 'label': 'NORMAL', 'icon': Icons.visibility},
      {'id': 'TERMICO', 'label': 'TÉRMICO', 'icon': Icons.thermostat},
      {'id': 'RAIOX', 'label': 'RAIO-X', 'icon': Icons.biotech},
      {'id': 'MEDIR', 'label': 'MEDIR', 'icon': Icons.straighten},
      {'id': 'ESPECULAR', 'label': 'ESPECULAR', 'icon': Icons.view_in_ar},
    ];

    return Container(
      height: 44,
      color: const Color(0xFF080F1C),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: modes.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final m = modes[index];
          final id = m['id'] as String;
          final isSelected = _cameraMode == id;

          return ChoiceChip(
            selected: isSelected,
            onSelected: (_) {
              setState(() {
                _cameraMode = isSelected && id != 'NORMAL' ? 'NORMAL' : id;
              });
            },
            avatar: Icon(
              m['icon'] as IconData,
              size: 15,
              color: isSelected ? Colors.black : const Color(0xFF00E5FF),
            ),
            label: Text(
              m['label'] as String,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: isSelected ? Colors.black : Colors.white,
              ),
            ),
            selectedColor: const Color(0xFF00E5FF),
            backgroundColor: const Color(0xFF0D1626),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(
                color: isSelected
                    ? const Color(0xFF00E5FF)
                    : const Color(0xFF00E5FF).withOpacity(0.35),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildInputBar() {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        color: const Color(0xFF0A1220),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
              tooltip: 'Câmera',
              onPressed: () => _pickImage(ImageSource.camera),
            ),
            IconButton(
              icon: const Icon(Icons.photo_library, color: Color(0xFF00E5FF)),
              tooltip: 'Galeria',
              onPressed: () => _pickImage(ImageSource.gallery),
            ),
            Expanded(
              child: TextField(
                controller: _textController,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Fale, digite ou envie uma imagem, Senhor.',
                  hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                  filled: true,
                  fillColor: const Color(0xFF0D1626),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                ),
                onSubmitted: (_) => _sendMessage(),
              ),
            ),
            const SizedBox(width: 6),
            IconButton(
              icon: const Icon(Icons.send, color: Color(0xFF00E5FF)),
              onPressed: _isLoading ? null : () => _sendMessage(),
            ),
            GestureDetector(
              onTap: _manualMicTap,
              child: CircleAvatar(
                radius: 21,
                backgroundColor: _isListening
                    ? const Color(0xFF00E676)
                    : const Color(0xFF00E5FF),
                child: Icon(
                  _isListening ? Icons.mic : Icons.mic_none,
                  color: Colors.black,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLeftHistoryDrawer() {
    return Drawer(
      backgroundColor: const Color(0xFF080F1C),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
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
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_circle, color: Color(0xFF00E5FF)),
                    tooltip: 'Nova Conversa',
                    onPressed: _startNewConversation,
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: _sessions.length,
                itemBuilder: (context, index) {
                  final session = _sessions[index];
                  final isCurrent = session.id == _currentSession.id;
                  return ListTile(
                    selected: isCurrent,
                    selectedTileColor:
                        const Color(0xFF00E5FF).withOpacity(0.14),
                    leading: Icon(
                      Icons.chat_bubble_outline,
                      size: 18,
                      color: isCurrent
                          ? const Color(0xFF00E5FF)
                          : Colors.white54,
                    ),
                    title: Text(
                      session.title,
                      style: TextStyle(
                        color: isCurrent ? const Color(0xFF00E5FF) : Colors.white,
                        fontSize: 13,
                        fontWeight:
                            isCurrent ? FontWeight.bold : FontWeight.normal,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${session.createdAt} • ${session.messages.length} msgs',
                      style:
                          const TextStyle(color: Colors.white38, fontSize: 11),
                    ),
                    onTap: () => _selectSession(session),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRightSettingsDrawer() {
    final cityController = TextEditingController(text: _cityName);
    return Drawer(
      backgroundColor: const Color(0xFF080F1C),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Row(
              children: [
                Icon(Icons.settings, color: Color(0xFF00E5FF)),
                SizedBox(width: 10),
                Text(
                  'CONFIGURAÇÕES',
                  style: TextStyle(
                    color: Color(0xFF00E5FF),
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                    fontSize: 15,
                  ),
                ),
              ],
            ),
            const Divider(color: Colors.white12, height: 24),
            SwitchListTile(
              title: const Text('Fala da B.E.L.I.N.H.A',
                  style: TextStyle(color: Colors.white, fontSize: 14)),
              subtitle: const Text('Ativa ou desativa resposta em áudio',
                  style: TextStyle(color: Colors.white54, fontSize: 11)),
              activeColor: const Color(0xFF00E5FF),
              value: _ttsEnabled,
              onChanged: (val) async {
                setState(() => _ttsEnabled = val);
                if (!val) await _flutterTts.stop();
                await _savePreferences();
              },
            ),
            SwitchListTile(
              title: const Text('Ativação "Ei, Belinha"',
                  style: TextStyle(color: Colors.white, fontSize: 14)),
              subtitle: const Text('Escuta contínua por palavra-chave',
                  style: TextStyle(color: Colors.white54, fontSize: 11)),
              activeColor: const Color(0xFF00E5FF),
              value: _wakeWordEnabled,
              onChanged: (val) async {
                setState(() {
                  _wakeWordEnabled = val;
                  _statusLabel =
                      val ? 'ESCUTANDO "EI, BELINHA"' : 'SISTEMA ONLINE';
                });
                if (val) {
                  _startPassiveListening();
                } else {
                  await _speech.stop();
                  setState(() => _isListening = false);
                }
                await _savePreferences();
              },
            ),
            SwitchListTile(
              title: const Text('Manter Servidor Ativo',
                  style: TextStyle(color: Colors.white, fontSize: 14)),
              subtitle: const Text('Evita hibernação enquanto o app está aberto',
                  style: TextStyle(color: Colors.white54, fontSize: 11)),
              activeColor: const Color(0xFF00E5FF),
              value: _keepAliveEnabled,
              onChanged: (val) async {
                setState(() => _keepAliveEnabled = val);
                await _savePreferences();
              },
            ),
            const SizedBox(height: 12),
            const Text('Velocidade da Voz',
                style: TextStyle(color: Colors.white70, fontSize: 13)),
            Slider(
              value: _speechRate,
              min: 0.3,
              max: 0.9,
              activeColor: const Color(0xFF00E5FF),
              onChanged: (val) {
                setState(() => _speechRate = val);
              },
              onChangeEnd: (val) async {
                await _flutterTts.setSpeechRate(val);
                await _savePreferences();
              },
            ),
            const SizedBox(height: 12),
            const Text('Cidade para Clima e Notícias',
                style: TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 6),
            TextField(
              controller: cityController,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                filled: true,
                fillColor: const Color(0xFF0D1626),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide.none,
                ),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.check, color: Color(0xFF00E5FF)),
                  onPressed: () async {
                    final newCity = cityController.text.trim();
                    if (newCity.isNotEmpty) {
                      setState(() => _cityName = newCity);
                      await _savePreferences();
                      Navigator.of(context).pop();
                      _fetchStartupBriefingIfChanged(forceSpeak: true);
                    }
                  },
                ),
              ),
            ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
              label: const Text('Limpar Histórico Local',
                  style: TextStyle(color: Colors.redAccent)),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.redAccent),
              ),
              onPressed: () async {
                setState(() {
                  _sessions.clear();
                  _currentSession = _createEmptySession();
                  _sessions.add(_currentSession);
                });
                await _saveSessions();
                if (mounted) Navigator.of(context).pop();
              },
            ),
          ],
        ),
      ),
    );
  }
}
