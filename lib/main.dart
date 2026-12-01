import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_background_service/flutter_background_service.dart';

void main() async {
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
        scaffoldBackgroundColor: const Color(0xFF040914),
        primaryColor: const Color(0xFF00E5FF),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFF00B8D4),
          surface: Color(0xFF0A1428),
        ),
      ),
      home: const BelinhaHomeScreen(),
    );
  }
}

class ChatMessage {
  final String id;
  final String sender;
  final String text;
  final String timestamp;
  final String? localImagePath;
  final String? base64Image;
  final String mode;

  ChatMessage({
    required this.id,
    required this.sender,
    required this.text,
    required this.timestamp,
    this.localImagePath,
    this.base64Image,
    this.mode = 'NORMAL',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'sender': sender,
        'text': text,
        'timestamp': timestamp,
        'localImagePath': localImagePath,
        'base64Image': base64Image,
        'mode': mode,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
        sender: json['sender'] ?? 'belinha',
        text: json['text'] ?? '',
        timestamp: json['timestamp'] ?? '',
        localImagePath: json['localImagePath'],
        base64Image: json['base64Image'],
        mode: json['mode'] ?? 'NORMAL',
      );
}

class ChatSession {
  final String id;
  String title;
  final String createdAt;
  List<ChatMessage> messages;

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
        id: json['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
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
    with SingleTickerProviderStateMixin {
  final String _serverUrl = 'https://belinha-cerebro.onrender.com/perguntar';

  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();

  late stt.SpeechToText _speech;
  late FlutterTts _tts;
  late AnimationController _pulseController;

  bool _isListening = false;
  bool _isProcessing = false;
  bool _isSpeaking = false;

  // Configurações persistentes
  bool _ttsEnabled = true;
  bool _wakeWordEnabled = true;
  bool _backgroundModeEnabled = false;
  double _speechRate = 0.52;
  String _city = 'Taubaté';

  // Modos de câmera/visão
  String _cameraMode = 'NORMAL'; // NORMAL, TERMICO, RAIOX, MEDIR, ESPECULAR
  File? _selectedImage;

  // Sessões e mensagens
  List<ChatSession> _sessions = [];
  late ChatSession _currentSession;

  Timer? _wakeWordWatchdog;

  @override
  void initState() {
    super.initState();
    _speech = stt.SpeechToText();
    _tts = FlutterTts();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _currentSession = ChatSession(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: 'Nova Sessão',
      createdAt: _formatNow(),
      messages: [],
    );

    _initEverything();
  }

  Future<void> _initEverything() async {
    await _loadSettingsAndHistory();
    await _initTts();
    await _initSpeech();

    // Sempre cria uma nova conversa limpa ao abrir o app
    setState(() {
      _currentSession = ChatSession(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: 'Conversa ${_formatNow()}',
        createdAt: _formatNow(),
        messages: [],
      );
      _sessions.insert(0, _currentSession);
    });
    await _saveSessions();

    // Briefing inteligente: só fala se as notícias mudarem
    await _fetchStartupBriefing(forceSpeak: false);

    if (_wakeWordEnabled) {
      _startWakeWordLoop();
    }
  }

  String _formatNow() {
    final now = DateTime.now();
    final d = now.day.toString().padLeft(2, '0');
    final m = now.month.toString().padLeft(2, '0');
    final h = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    return '$d/$m $h:$min';
  }

  Future<void> _loadSettingsAndHistory() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _ttsEnabled = prefs.getBool('tts_enabled') ?? true;
      _wakeWordEnabled = prefs.getBool('wake_word_enabled') ?? true;
      _backgroundModeEnabled = prefs.getBool('bg_enabled') ?? false;
      _speechRate = prefs.getDouble('speech_rate') ?? 0.52;
      _city = prefs.getString('user_city') ?? 'Taubaté';

      final rawSessions = prefs.getString('chat_sessions_v18');
      if (rawSessions != null && rawSessions.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawSessions) as List<dynamic>;
          _sessions = decoded
              .map((e) => ChatSession.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        } catch (_) {
          _sessions = [];
        }
      }
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('tts_enabled', _ttsEnabled);
    await prefs.setBool('wake_word_enabled', _wakeWordEnabled);
    await prefs.setBool('bg_enabled', _backgroundModeEnabled);
    await prefs.setDouble('speech_rate', _speechRate);
    await prefs.setString('user_city', _city);
  }

  Future<void> _saveSessions() async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = _sessions.take(25).toList();
    await prefs.setString(
      'chat_sessions_v18',
      jsonEncode(trimmed.map((s) => s.toJson()).toList()),
    );
  }

  Future<void> _initTts() async {
    await _tts.setLanguage('pt-BR');
    await _tts.setSpeechRate(_speechRate);
    await _tts.setPitch(1.05);
    _tts.setStartHandler(() {
      if (mounted) setState(() => _isSpeaking = true);
    });
    _tts.setCompletionHandler(() {
      if (mounted) {
        setState(() => _isSpeaking = false);
        if (_wakeWordEnabled && !_isListening) {
          _listenContinuously();
        }
      }
    });
    _tts.setCancelHandler(() {
      if (mounted) setState(() => _isSpeaking = false);
    });
  }

  Future<void> _speak(String text) async {
    if (!_ttsEnabled || text.trim().isEmpty) return;
    if (_isListening) {
      await _speech.stop();
      if (mounted) setState(() => _isListening = false);
    }
    final cleanText = text
        .replaceAll(RegExp(r'[*#_`>]'), '')
        .replaceAll(RegExp(r'https?://\S+'), '');
    await _tts.setSpeechRate(_speechRate);
    await _tts.speak(cleanText);
  }

  Future<void> _stopSpeaking() async {
    await _tts.stop();
    if (mounted) setState(() => _isSpeaking = false);
  }

  Future<void> _initSpeech() async {
    await _speech.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          if (mounted) setState(() => _isListening = false);
          if (_wakeWordEnabled && !_isSpeaking && !_isProcessing) {
            Future.delayed(const Duration(milliseconds: 500), () {
              if (_wakeWordEnabled && !_isSpeaking && !_isProcessing && !_isListening) {
                _listenContinuously();
              }
            });
          }
        }
      },
      onError: (_) {
        if (mounted) setState(() => _isListening = false);
      },
    );
  }

  void _startWakeWordLoop() {
    _wakeWordWatchdog?.cancel();
    _wakeWordWatchdog = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_wakeWordEnabled && !_isListening && !_isSpeaking && !_isProcessing) {
        _listenContinuously();
      }
    });
    _listenContinuously();
  }

  Future<void> _listenContinuously() async {
    if (!_speech.isAvailable || _isListening || _isSpeaking) return;
    try {
      setState(() => _isListening = true);
      await _speech.listen(
        localeId: 'pt_BR',
        listenMode: stt.ListenMode.dictation,
        partialResults: true,
        onResult: (result) {
          final words = result.recognizedWords.trim();
          if (words.isEmpty) return;
          final lower = words.toLowerCase();

          if (!_wakeWordEnabled) {
            _textController.text = words;
            if (result.finalResult) {
              _sendMessage(words);
            }
            return;
          }

          final triggers = [
            'ei belinha',
            'ei, belinha',
            'oi belinha',
            'belinha',
          ];

          for (final t in triggers) {
            if (lower.contains(t)) {
              final idx = lower.indexOf(t);
              final command = words.substring(idx + t.length).trim();
              _textController.text = command.isNotEmpty ? command : 'Oi, Belinha';
              if (result.finalResult) {
                _speech.stop();
                setState(() => _isListening = false);
                _sendMessage(command.isNotEmpty ? command : 'Oi, Belinha');
              }
              break;
            }
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _isListening = false);
    }
  }

  Future<void> _toggleManualMic() async {
    if (_isSpeaking) {
      await _stopSpeaking();
    }
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      return;
    }
    setState(() => _isListening = true);
    await _speech.listen(
      localeId: 'pt_BR',
      listenMode: stt.ListenMode.confirmation,
      partialResults: true,
      onResult: (result) {
        setState(() {
          _textController.text = result.recognizedWords;
        });
        if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
          _sendMessage(result.recognizedWords.trim());
        }
      },
    );
  }

  Future<void> _fetchStartupBriefing({required bool forceSpeak}) async {
    setState(() => _isProcessing = true);
    try {
      final response = await http
          .post(
            Uri.parse(_serverUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'pergunta': '__APP_ABERTO__',
              'modo': 'NORMAL',
              'cidade': _city,
            }),
          )
          .timeout(const Duration(seconds: 65));

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final resposta = (data['resposta'] ?? '').toString().trim();
        final newsHash = (data['news_hash'] ?? resposta).toString();

        final prefs = await SharedPreferences.getInstance();
        final lastHash = prefs.getString('ultimo_briefing_hash') ?? '';

        if (resposta.isNotEmpty) {
          final isNewBriefing = forceSpeak || (newsHash != lastHash);
          if (isNewBriefing) {
            await prefs.setString('ultimo_briefing_hash', newsHash);
            _addMessage('belinha', resposta, mode: 'NORMAL');
            await _speak(resposta);
          } else {
            _addMessage(
              'belinha',
              'Sistemas online, Senhor. Nenhuma novidade urgente desde a última leitura. Estou pronta para os seus comandos.',
              mode: 'NORMAL',
            );
          }
        }
      }
    } catch (_) {
      _addMessage(
        'belinha',
        'Sistemas online, Senhor. Estou pronta para os seus comandos.',
        mode: 'NORMAL',
      );
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  void _addMessage(
    String sender,
    String text, {
    String? localImagePath,
    String? base64Image,
    String mode = 'NORMAL',
  }) {
    final msg = ChatMessage(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      sender: sender,
      text: text,
      timestamp: _formatNow(),
      localImagePath: localImagePath,
      base64Image: base64Image,
      mode: mode,
    );
    setState(() {
      _currentSession.messages.add(msg);
      if (sender == 'user' && _currentSession.messages.length <= 2) {
        _currentSession.title =
            text.length > 28 ? '${text.substring(0, 28)}...' : text;
      }
    });
    _saveSessions();
    Future.delayed(const Duration(milliseconds: 120), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _pickImage(ImageSource source) async {
    final picked = await _picker.pickImage(
      source: source,
      maxWidth: 1280,
      imageQuality: 85,
    );
    if (picked != null) {
      setState(() {
        _selectedImage = File(picked.path);
      });
    }
  }

  Future<void> _sendMessage([String? overrideText]) async {
    final prompt = (overrideText ?? _textController.text).trim();
    final imageFile = _selectedImage;

    if (prompt.isEmpty && imageFile == null) return;

    final effectivePrompt = prompt.isNotEmpty
        ? prompt
        : _cameraMode == 'TERMICO'
            ? 'Aplicar visão térmica nesta imagem'
            : _cameraMode == 'RAIOX'
                ? 'Aplicar visão raio-x nesta imagem'
                : _cameraMode == 'MEDIR'
                    ? 'Medir dimensões, área e volume'
                    : _cameraMode == 'ESPECULAR'
                        ? 'Realizar especulação visual com medidas'
                        : 'Analise esta imagem';

    _textController.clear();
    setState(() {
      _selectedImage = null;
      _isProcessing = true;
    });

    _addMessage(
      'user',
      effectivePrompt,
      localImagePath: imageFile?.path,
      mode: _cameraMode,
    );

    try {
      String? imageBase64;
      if (imageFile != null) {
        final bytes = await imageFile.readAsBytes();
        imageBase64 = base64Encode(bytes);
      }

      final response = await http
          .post(
            Uri.parse(_serverUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'pergunta': effectivePrompt,
              'modo': _cameraMode,
              'cidade': _city,
              'imagem_base64': imageBase64,
            }),
          )
          .timeout(const Duration(seconds: 75));

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final resposta =
            (data['resposta'] ?? 'Sem resposta do servidor.').toString();
        final imgGerada = data['imagem_gerada_base64']?.toString();

        _addMessage(
          'belinha',
          resposta,
          base64Image: (imgGerada != null && imgGerada.isNotEmpty)
              ? imgGerada
              : null,
          mode: _cameraMode,
        );
        await _speak(resposta);
      } else {
        final err = 'Erro de comunicação (${response.statusCode}), Senhor.';
        _addMessage('belinha', err);
        await _speak(err);
      }
    } catch (e) {
      const msg =
          'Os servidores demoraram a responder, Senhor. Tente novamente em instantes.';
      _addMessage('belinha', msg);
      await _speak(msg);
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  void _startNewSession() {
    setState(() {
      _currentSession = ChatSession(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: 'Nova Conversa ${_formatNow()}',
        createdAt: _formatNow(),
        messages: [],
      );
      _sessions.insert(0, _currentSession);
    });
    _saveSessions();
    Navigator.of(context).pop();
  }

  ColorFilter? _getModeColorFilter(String mode) {
    if (mode == 'TERMICO') {
      return const ColorFilter.matrix([
        1.4, -0.3, -0.2, 0, 35,
        0.2, 0.9, -0.3, 0, 10,
        -0.5, -0.2, 1.6, 0, 45,
        0, 0, 0, 1, 0,
      ]);
    }
    if (mode == 'RAIOX') {
      return const ColorFilter.matrix([
        -0.4, -0.4, 0.2, 0, 180,
        -0.2, -0.2, 0.6, 0, 210,
        0.2, 0.4, 0.9, 0, 245,
        0, 0, 0, 1, 0,
      ]);
    }
    return null;
  }

  Widget _buildModeChip(String mode, String label, IconData icon, Color color) {
    final active = _cameraMode == mode;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          _cameraMode = (active && mode != 'NORMAL') ? 'NORMAL' : mode;
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active ? color.withOpacity(0.22) : const Color(0xFF0A162C),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: active ? color : Colors.white24,
            width: active ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: active ? color : Colors.white70),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: active ? color : Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLeftDrawer() {
    return Drawer(
      backgroundColor: const Color(0xFF060E1F),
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
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF00E5FF).withOpacity(0.18),
                  foregroundColor: const Color(0xFF00E5FF),
                  minimumSize: const Size(double.infinity, 44),
                  side: const BorderSide(color: Color(0xFF00E5FF)),
                ),
                onPressed: _startNewSession,
                icon: const Icon(Icons.add),
                label: const Text('NOVA CONVERSA'),
              ),
            ),
            const Divider(color: Colors.white12, height: 24),
            Expanded(
              child: ListView.builder(
                itemCount: _sessions.length,
                itemBuilder: (context, index) {
                  final session = _sessions[index];
                  final selected = session.id == _currentSession.id;
                  return ListTile(
                    selected: selected,
                    selectedTileColor:
                        const Color(0xFF00E5FF).withOpacity(0.12),
                    leading: Icon(
                      Icons.chat_bubble_outline,
                      size: 18,
                      color: selected
                          ? const Color(0xFF00E5FF)
                          : Colors.white54,
                    ),
                    title: Text(
                      session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? Colors.white : Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Text(
                      '${session.createdAt} • ${session.messages.length} msgs',
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11,
                      ),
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
    );
  }

  Widget _buildRightSettingsDrawer() {
    final cityController = TextEditingController(text: _city);
    return Drawer(
      backgroundColor: const Color(0xFF060E1F),
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Row(
              children: [
                Icon(Icons.settings, color: Color(0xFF00E5FF)),
                SizedBox(width: 10),
                Text(
                  'CONFIGURAÇÕES HUD',
                  style: TextStyle(
                    color: Color(0xFF00E5FF),
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.1,
                  ),
                ),
              ],
            ),
            const Divider(color: Colors.white12, height: 24),
            SwitchListTile(
              activeColor: const Color(0xFF00E5FF),
              title: const Text('Fala da B.E.L.I.N.H.A'),
              subtitle: Text(_ttsEnabled ? 'Áudio ativado' : 'Modo só leitura'),
              value: _ttsEnabled,
              onChanged: (val) async {
                setState(() => _ttsEnabled = val);
                if (!val) await _stopSpeaking();
                await _saveSettings();
              },
            ),
            SwitchListTile(
              activeColor: const Color(0xFF00E5FF),
              title: const Text('Ativação "Ei, Belinha"'),
              subtitle: const Text('Escuta contínua por voz'),
              value: _wakeWordEnabled,
              onChanged: (val) async {
                setState(() => _wakeWordEnabled = val);
                await _saveSettings();
                if (val) {
                  _startWakeWordLoop();
                } else {
                  _wakeWordWatchdog?.cancel();
                  await _speech.stop();
                  setState(() => _isListening = false);
                }
              },
            ),
            SwitchListTile(
              activeColor: const Color(0xFF00E5FF),
              title: const Text('Modo Segundo Plano'),
              subtitle: const Text('Manter serviço ativo'),
              value: _backgroundModeEnabled,
              onChanged: (val) async {
                setState(() => _backgroundModeEnabled = val);
                await _saveSettings();
                try {
                  final service = FlutterBackgroundService();
                  if (val) {
                    await service.startService();
                  } else {
                    service.invoke('stopService');
                  }
                } catch (_) {}
              },
            ),
            const SizedBox(height: 12),
            Text(
              'Velocidade da Voz: ${_speechRate.toStringAsFixed(2)}',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            Slider(
              activeColor: const Color(0xFF00E5FF),
              min: 0.3,
              max: 0.9,
              value: _speechRate,
              onChanged: (val) async {
                setState(() => _speechRate = val);
                await _tts.setSpeechRate(val);
                await _saveSettings();
              },
            ),
            const SizedBox(height: 12),
            const Text(
              'Cidade (Clima e Notícias)',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: cityController,
                    style: const TextStyle(fontSize: 13),
                    decoration: const InputDecoration(
                      isDense: true,
                      border: OutlineInputBorder(),
                      hintText: 'Ex: Taubaté',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00E5FF),
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () async {
                    final nova = cityController.text.trim();
                    if (nova.isNotEmpty) {
                      setState(() => _city = nova);
                      await _saveSettings();
                      if (mounted) Navigator.of(context).pop();
                    }
                  },
                  child: const Text('OK'),
                ),
              ],
            ),
            const Divider(color: Colors.white12, height: 32),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.redAccent,
                side: const BorderSide(color: Colors.redAccent),
              ),
              onPressed: () async {
                final prefs = await SharedPreferences.getInstance();
                await prefs.remove('chat_sessions_v18');
                setState(() {
                  _sessions.clear();
                  _currentSession = ChatSession(
                    id: DateTime.now().millisecondsSinceEpoch.toString(),
                    title: 'Nova Conversa',
                    createdAt: _formatNow(),
                    messages: [],
                  );
                  _sessions.add(_currentSession);
                });
                if (mounted) Navigator.of(context).pop();
              },
              icon: const Icon(Icons.delete_outline),
              label: const Text('LIMPAR HISTÓRICO LOCAL'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _wakeWordWatchdog?.cancel();
    _pulseController.dispose();
    _textController.dispose();
    _scrollController.dispose();
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: _buildLeftDrawer(),
      endDrawer: _buildRightSettingsDrawer(),
      appBar: AppBar(
        backgroundColor: const Color(0xFF060E1F),
        elevation: 0,
        leading: Builder(
          builder: (ctx) => IconButton(
            icon: const Icon(Icons.menu, color: Color(0xFF00E5FF)),
            tooltip: 'Conversas anteriores',
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          ),
        ),
        title: Row(
          children: [
            ScaleTransition(
              scale: Tween(begin: 0.9, end: 1.1).animate(_pulseController),
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _isListening
                      ? Colors.greenAccent
                      : _isSpeaking
                          ? Colors.amberAccent
                          : const Color(0xFF00E5FF),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF00E5FF).withOpacity(0.6),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'B.E.L.I.N.H.A',
                style: TextStyle(
                  color: Color(0xFF00E5FF),
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (_isSpeaking)
            IconButton(
              icon: const Icon(Icons.volume_off, color: Colors.amberAccent),
              tooltip: 'Silenciar fala atual',
              onPressed: _stopSpeaking,
            ),
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFF00E5FF)),
            tooltip: 'Atualizar clima e notícias',
            onPressed: () => _fetchStartupBriefing(forceSpeak: true),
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
      body: Column(
        children: [
          if (_isProcessing)
            const LinearProgressIndicator(
              minHeight: 2,
              color: Color(0xFF00E5FF),
              backgroundColor: Color(0xFF0A162C),
            ),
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
                            border: Border.all(
                              color: const Color(0xFF00E5FF),
                              width: 2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color:
                                    const Color(0xFF00E5FF).withOpacity(0.25),
                                blurRadius: 24,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.graphic_eq,
                            size: 44,
                            color: Color(0xFF00E5FF),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'B.E.L.I.N.H.A ONLINE',
                          style: TextStyle(
                            color: Color(0xFF00E5FF),
                            letterSpacing: 1.4,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(12),
                    itemCount: _currentSession.messages.length,
                    itemBuilder: (context, index) {
                      final msg = _currentSession.messages[index];
                      final isUser = msg.sender == 'user';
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
                                ? const Color(0xFF0D2B45)
                                : const Color(0xFF091326),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isUser
                                  ? const Color(0xFF00E5FF).withOpacity(0.5)
                                  : Colors.white12,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (msg.mode != 'NORMAL')
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Text(
                                    'MODO ${msg.mode}',
                                    style: const TextStyle(
                                      color: Color(0xFF00E5FF),
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 1.0,
                                    ),
                                  ),
                                ),
                              if (msg.localImagePath != null &&
                                  File(msg.localImagePath!).existsSync())
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: ColorFiltered(
                                      colorFilter:
                                          _getModeColorFilter(msg.mode) ??
                                              const ColorFilter.mode(
                                                Colors.transparent,
                                                BlendMode.dst,
                                              ),
                                      child: Image.file(
                                        File(msg.localImagePath!),
                                        height: 190,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                ),
                              if (msg.base64Image != null &&
                                  msg.base64Image!.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.memory(
                                      base64Decode(msg.base64Image!),
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                ),
                              SelectableText(
                                msg.text,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  height: 1.38,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                msg.timestamp,
                                style: const TextStyle(
                                  color: Colors.white38,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (_selectedImage != null)
            Container(
              color: const Color(0xFF081428),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: ColorFiltered(
                      colorFilter: _getModeColorFilter(_cameraMode) ??
                          const ColorFilter.mode(
                            Colors.transparent,
                            BlendMode.dst,
                          ),
                      child: Image.file(
                        _selectedImage!,
                        width: 54,
                        height: 54,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Imagem pronta • Modo $_cameraMode',
                      style: const TextStyle(
                        color: Color(0xFF00E5FF),
                        fontSize: 12,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: () => setState(() => _selectedImage = null),
                  ),
                ],
              ),
            ),
          // Modos de câmera junto da conversa
          Container(
            color: const Color(0xFF060E1F),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildModeChip(
                    'NORMAL',
                    'NORMAL',
                    Icons.visibility,
                    const Color(0xFF00E5FF),
                  ),
                  _buildModeChip(
                    'TERMICO',
                    'TÉRMICO',
                    Icons.local_fire_department,
                    Colors.deepOrangeAccent,
                  ),
                  _buildModeChip(
                    'RAIOX',
                    'RAIO-X',
                    Icons.biotech,
                    Colors.cyanAccent,
                  ),
                  _buildModeChip(
                    'MEDIR',
                    'MEDIR',
                    Icons.straighten,
                    Colors.greenAccent,
                  ),
                  _buildModeChip(
                    'ESPECULAR',
                    'ESPECULAR',
                    Icons.view_in_ar,
                    Colors.purpleAccent,
                  ),
                ],
              ),
            ),
          ),
          // Barra inferior de entrada
          Container(
            color: const Color(0xFF060E1F),
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                  tooltip: 'Câmera',
                  onPressed: () => _pickImage(ImageSource.camera),
                ),
                IconButton(
                  icon:
                      const Icon(Icons.photo_library, color: Color(0xFF00E5FF)),
                  tooltip: 'Galeria',
                  onPressed: () => _pickImage(ImageSource.gallery),
                ),
                Expanded(
                  child: TextField(
                    controller: _textController,
                    onSubmitted: (_) => _sendMessage(),
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Comando para B.E.L.I.N.H.A...',
                      hintStyle: const TextStyle(color: Colors.white38),
                      filled: true,
                      fillColor: const Color(0xFF0B1830),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(22),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  icon: const Icon(Icons.send, color: Color(0xFF00E5FF)),
                  onPressed: () => _sendMessage(),
                ),
                GestureDetector(
                  onTap: _toggleManualMic,
                  child: CircleAvatar(
                    radius: 20,
                    backgroundColor: _isListening
                        ? Colors.greenAccent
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
        ],
      ),
    );
  }
}
