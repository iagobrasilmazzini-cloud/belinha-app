import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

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
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E5FF),
          secondary: Color(0xFF00B8D4),
        ),
      ),
      home: const BelinhaHomePage(),
    );
  }
}

class MensagemChat {
  final String autor; // 'usuario' ou 'belinha'
  final String texto;
  final String modo;
  final Uint8List? imagemEnviada;
  final Uint8List? imagemGerada;
  final DateTime hora;

  MensagemChat({
    required this.autor,
    required this.texto,
    this.modo = 'normal',
    this.imagemEnviada,
    this.imagemGerada,
    DateTime? hora,
  }) : hora = hora ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'autor': autor,
        'texto': texto,
        'modo': modo,
        'imagemEnviada': imagemEnviada != null ? base64Encode(imagemEnviada!) : null,
        'imagemGerada': imagemGerada != null ? base64Encode(imagemGerada!) : null,
        'hora': hora.toIso8601String(),
      };

  factory MensagemChat.fromJson(Map<String, dynamic> map) => MensagemChat(
        autor: map['autor'] ?? 'belinha',
        texto: map['texto'] ?? '',
        modo: map['modo'] ?? 'normal',
        imagemEnviada: map['imagemEnviada'] != null ? base64Decode(map['imagemEnviada']) : null,
        imagemGerada: map['imagemGerada'] != null ? base64Decode(map['imagemGerada']) : null,
        hora: DateTime.tryParse(map['hora'] ?? '') ?? DateTime.now(),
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

  factory SessaoConversa.fromJson(Map<String, dynamic> map) => SessaoConversa(
        id: map['id'] ?? DateTime.now().millisecondsSinceEpoch.toString(),
        titulo: map['titulo'] ?? 'Conversa',
        mensagens: (map['mensagens'] as List<dynamic>? ?? [])
            .map((e) => MensagemChat.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class BelinhaHomePage extends StatefulWidget {
  const BelinhaHomePage({super.key});

  @override
  State<BelinhaHomePage> createState() => _BelinhaHomePageState();
}

class _BelinhaHomePageState extends State<BelinhaHomePage> with SingleTickerProviderStateMixin {
  static const String _serverUrl = 'https://belinha-cerebro.onrender.com/conversar';

  final TextEditingController _textController = TextEditingController();
  final TextEditingController _cidadeController = TextEditingController(text: 'Taubaté');
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();
  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();

  late AnimationController _pulseController;

  List<SessaoConversa> _sessoes = [];
  int _sessaoAtualIndex = 0;

  String _modoSelecionado = 'normal'; // normal, termico, raiox, medir, especular
  Uint8List? _imagemPendente;

  bool _vozAtiva = true;
  bool _eiBelinhaAtivo = false;
  bool _segundoPlanoAtivo = false;
  double _velocidadeVoz = 0.52;
  String _cidadeAtual = 'Taubaté';

  bool _carregando = false;
  bool _ouvindoManual = false;
  bool _falando = false;
  String _textoParcialVoz = '';
  bool _speechInicializado = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _iniciarSessoes().then((_) {
      _solicitarBriefingInicial();
    });
    _configurarTts();
    _inicializarVoz();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _textController.dispose();
    _cidadeController.dispose();
    _scrollController.dispose();
    _tts.stop();
    _speech.stop();
    super.dispose();
  }

  File get _arquivoHistorico => File('${Directory.systemTemp.path}/belinha_sessoes_v17.json');

  Future<void> _iniciarSessoes() async {
    try {
      if (await _arquivoHistorico.exists()) {
        final conteudo = await _arquivoHistorico.readAsString();
        final decoded = jsonDecode(conteudo) as List<dynamic>;
        if (decoded.isNotEmpty) {
          setState(() {
            _sessoes = decoded.map((e) => SessaoConversa.fromJson(Map<String, dynamic>.from(e))).toList();
            _sessaoAtualIndex = 0;
          });
          return;
        }
      }
    } catch (_) {}
    setState(() {
      _sessoes = [
        SessaoConversa(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          titulo: 'Sessão Principal',
          mensagens: [],
        ),
      ];
      _sessaoAtualIndex = 0;
    });
  }

  Future<void> _salvarSessoesLocal() async {
    try {
      final jsonStr = jsonEncode(_sessoes.map((s) => s.toJson()).toList());
      await _arquivoHistorico.writeAsString(jsonStr);
    } catch (_) {}
  }

  SessaoConversa get _sessaoAtual => _sessoes[_sessaoAtualIndex];

  Future<void> _configurarTts() async {
    await _tts.setLanguage('pt-BR');
    await _tts.setSpeechRate(_velocidadeVoz);
    await _tts.setPitch(1.05);
    _tts.setStartHandler(() {
      if (mounted) setState(() => _falando = true);
    });
    _tts.setCompletionHandler(() {
      if (mounted) setState(() => _falando = false);
      if (_eiBelinhaAtivo) {
        _iniciarVigiliaEiBelinha();
      }
    });
    _tts.setCancelHandler(() {
      if (mounted) setState(() => _falando = false);
    });
  }

  Future<void> _falar(String texto) async {
    if (!_vozAtiva || texto.trim().isEmpty) return;
    final limpo = texto.replaceAll(RegExp(r'[*#`_]'), '');
    await _tts.stop();
    await _tts.setSpeechRate(_velocidadeVoz);
    await _tts.speak(limpo);
  }

  Future<void> _inicializarVoz() async {
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        await Permission.microphone.request();
      }
      _speechInicializado = await _speech.initialize(
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            if (mounted && _ouvindoManual) {
              setState(() => _ouvindoManual = false);
            }
            if (_eiBelinhaAtivo && !_ouvindoManual && !_falando && !_carregando) {
              Future.delayed(const Duration(milliseconds: 500), () {
                if (_eiBelinhaAtivo && !_ouvindoManual && !_falando) {
                  _iniciarVigiliaEiBelinha();
                }
              });
            }
          }
        },
        onError: (_) {
          if (mounted) setState(() => _ouvindoManual = false);
        },
      );
    } catch (_) {}
  }

  Future<void> _iniciarVigiliaEiBelinha() async {
    if (!_eiBelinhaAtivo || !_speechInicializado || _ouvindoManual || _falando) return;
    try {
      await _speech.listen(
        localeId: 'pt_BR',
        listenFor: const Duration(seconds: 25),
        pauseFor: const Duration(seconds: 3),
        partialResults: true,
        onResult: (res) {
          final falado = res.recognizedWords.toLowerCase();
          if (falado.contains('belinha')) {
            _speech.stop();
            final pos = falado.indexOf('belinha');
            final resto = res.recognizedWords.substring(pos + 'belinha'.length).trim();
            if (resto.length > 3 && res.finalResult) {
              _enviarMensagem(textoDireto: resto);
            } else {
              _falar('Pois não, Senhor?').then((_) {
                Future.delayed(const Duration(milliseconds: 400), _alternarMicrofoneManual);
              });
            }
          }
        },
      );
    } catch (_) {}
  }

  Future<void> _alternarMicrofoneManual() async {
    if (_ouvindoManual) {
      await _speech.stop();
      setState(() => _ouvindoManual = false);
      if (_textoParcialVoz.trim().isNotEmpty) {
        final cmd = _textoParcialVoz.trim();
        _textoParcialVoz = '';
        _enviarMensagem(textoDireto: cmd);
      }
      return;
    }

    await _tts.stop();
    await _speech.stop();
    await Future.delayed(const Duration(milliseconds: 200));

    if (!_speechInicializado) {
      await _inicializarVoz();
    }
    if (!_speechInicializado) return;

    setState(() {
      _ouvindoManual = true;
      _textoParcialVoz = '';
    });

    await _speech.listen(
      localeId: 'pt_BR',
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 4),
      partialResults: true,
      onResult: (result) {
        setState(() {
          _textoParcialVoz = result.recognizedWords;
          _textController.text = result.recognizedWords;
        });
        if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
          final textoFinal = result.recognizedWords.trim();
          setState(() {
            _ouvindoManual = false;
            _textoParcialVoz = '';
          });
          _enviarMensagem(textoDireto: textoFinal);
        }
      },
    );
  }

  Future<void> _solicitarBriefingInicial() async {
    setState(() => _carregando = true);
    try {
      final resp = await http
          .post(
            Uri.parse(_serverUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'mensagem': '__APP_ABERTO__',
              'modo': 'briefing',
              'cidade': _cidadeAtual,
              'sessao_id': _sessaoAtual.id,
            }),
          )
          .timeout(const Duration(seconds: 45));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        final texto = (data['resposta'] ?? '').toString().trim();
        if (texto.isNotEmpty && mounted) {
          setState(() {
            _sessaoAtual.mensagens.add(
              MensagemChat(
                autor: 'belinha',
                texto: texto,
                modo: 'briefing',
              ),
            );
          });
          _salvarSessoesLocal();
          _rolarParaFim();
          await _falar(texto);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sessaoAtual.mensagens.add(
            MensagemChat(
              autor: 'belinha',
              texto: 'Sistemas online, Senhor. Conectando aos satélites de clima e notícias de $_cidadeAtual...',
            ),
          );
        });
      }
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  Future<void> _selecionarImagem(ImageSource source) async {
    try {
      final XFile? picked = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 85,
      );
      if (picked != null) {
        final bytes = await picked.readAsBytes();
        setState(() {
          _imagemPendente = bytes;
        });
      }
    } catch (_) {}
  }

  Future<void> _enviarMensagem({String? textoDireto}) async {
    final texto = (textoDireto ?? _textController.text).trim();
    final img = _imagemPendente;
    if (texto.isEmpty && img == null) return;

    final modoEnvio = _modoSelecionado;
    final textoExibicao = texto.isNotEmpty
        ? texto
        : (modoEnvio == 'termico'
            ? 'Ativar varredura térmica FLIR'
            : modoEnvio == 'raiox'
                ? 'Ativar escaneamento Raio-X estrutural'
                : modoEnvio == 'medir'
                    ? 'Calcular medidas, área e volume'
                    : modoEnvio == 'especular'
                        ? 'Projetar simulação arquitetônica'
                        : 'Analisar imagem');

    setState(() {
      _sessaoAtual.mensagens.add(
        MensagemChat(
          autor: 'usuario',
          texto: textoExibicao,
          modo: modoEnvio,
          imagemEnviada: img,
        ),
      );
      if (_sessaoAtual.titulo == 'Sessão Principal' || _sessaoAtual.titulo == 'Nova Conversa') {
        _sessaoAtual.titulo = textoExibicao.length > 26
            ? '${textoExibicao.substring(0, 26)}...'
            : textoExibicao;
      }
      _textController.clear();
      _imagemPendente = null;
      _carregando = true;
    });
    _salvarSessoesLocal();
    _rolarParaFim();

    try {
      final payload = <String, dynamic>{
        'mensagem': textoExibicao,
        'modo': modoEnvio,
        'cidade': _cidadeAtual,
        'sessao_id': _sessaoAtual.id,
        'imagem_base64': img != null ? base64Encode(img) : null,
      };

      final resp = await http
          .post(
            Uri.parse(_serverUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 75));

      if (resp.statusCode == 200) {
        final data = jsonDecode(utf8.decode(resp.bodyBytes));
        final respostaTexto = (data['resposta'] ?? 'Processado, Senhor.').toString();
        final imgGenB64 = data['imagem_gerada_base64'];
        Uint8List? imgGenBytes;
        if (imgGenB64 != null && imgGenB64.toString().isNotEmpty) {
          try {
            imgGenBytes = base64Decode(imgGenB64.toString());
          } catch (_) {}
        }

        if (mounted) {
          setState(() {
            _sessaoAtual.mensagens.add(
              MensagemChat(
                autor: 'belinha',
                texto: respostaTexto,
                modo: modoEnvio,
                imagemGerada: imgGenBytes,
              ),
            );
          });
          _salvarSessoesLocal();
          _rolarParaFim();
          await _falar(respostaTexto);
        }
      } else {
        throw Exception('HTTP ${resp.statusCode}');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _sessaoAtual.mensagens.add(
            MensagemChat(
              autor: 'belinha',
              texto: 'Senhor, o servidor demorou para responder. Verifique a conexão e tente novamente.',
            ),
          );
        });
      }
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  void _rolarParaFim() {
    Future.delayed(const Duration(milliseconds: 150), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _novaConversa() {
    setState(() {
      _sessoes.insert(
        0,
        SessaoConversa(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          titulo: 'Nova Conversa',
          mensagens: [],
        ),
      );
      _sessaoAtualIndex = 0;
    });
    _salvarSessoesLocal();
    Navigator.pop(context);
  }

  ColorFilter? _obterColorFilterPreview(String modo) {
    if (modo == 'termico') {
      // Paleta Ironbow FLIR (frio azul/roxo -> quente vermelho/amarelo)
      return const ColorFilter.matrix([
        1.4, -0.3, -0.2, 0, 20,
        0.2, 0.9, -0.3, 0, -10,
        -0.5, -0.2, 1.6, 0, 45,
        0, 0, 0, 1, 0,
      ]);
    }
    if (modo == 'raiox') {
      // Radiografia translúcida azul-ciano invertida
      return const ColorFilter.matrix([
        -0.65, -0.65, -0.65, 0, 210,
        -0.35, -0.35, -0.35, 0, 240,
        -0.15, -0.15, -0.15, 0, 255,
        0, 0, 0, 1, 0,
      ]);
    }
    return null;
  }

  Widget _aplicarFiltroVisual(Widget child, String modo) {
    final cf = _obterColorFilterPreview(modo);
    if (cf == null) return child;
    return ColorFiltered(colorFilter: cf, child: child);
  }

  void _abrirConfiguracoes() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0B1320),
      isScrollControlled: true,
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.settings, color: Color(0xFF00E5FF)),
                      SizedBox(width: 10),
                      Text(
                        'CONFIGURAÇÕES B.E.L.I.N.H.A',
                        style: TextStyle(
                          color: Color(0xFF00E5FF),
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ],
                  ),
                  const Divider(color: Colors.white12, height: 24),
                  SwitchListTile(
                    activeColor: const Color(0xFF00E5FF),
                    title: const Text('Fala da B.E.L.I.N.H.A (Áudio)'),
                    subtitle: Text(_vozAtiva ? 'Ligada (fala as respostas)' : 'Desligada (modo só leitura)'),
                    value: _vozAtiva,
                    onChanged: (v) {
                      setState(() => _vozAtiva = v);
                      setModalState(() {});
                      if (!v) _tts.stop();
                    },
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xFF00E5FF),
                    title: const Text('Ativação por Voz ("Ei, Belinha")'),
                    subtitle: const Text('Escuta contínua para despertar por voz'),
                    value: _eiBelinhaAtivo,
                    onChanged: (v) {
                      setState(() => _eiBelinhaAtivo = v);
                      setModalState(() {});
                      if (v) {
                        _iniciarVigiliaEiBelinha();
                      } else {
                        _speech.stop();
                      }
                    },
                  ),
                  SwitchListTile(
                    activeColor: const Color(0xFF00E5FF),
                    title: const Text('Modo Segundo Plano'),
                    subtitle: const Text('Manter serviços ativos em standby'),
                    value: _segundoPlanoAtivo,
                    onChanged: (v) {
                      setState(() => _segundoPlanoAtivo = v);
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  Text('Velocidade da Voz: ${(_velocidadeVoz * 2).toStringAsFixed(1)}x',
                      style: const TextStyle(color: Colors.white70, fontSize: 13)),
                  Slider(
                    activeColor: const Color(0xFF00E5FF),
                    min: 0.3,
                    max: 0.85,
                    value: _velocidadeVoz,
                    onChanged: (v) {
                      setState(() => _velocidadeVoz = v);
                      setModalState(() {});
                      _tts.setSpeechRate(v);
                    },
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _cidadeController,
                          decoration: const InputDecoration(
                            labelText: 'Cidade (Clima e Notícias)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00E5FF),
                          foregroundColor: Colors.black,
                        ),
                        onPressed: () {
                          setState(() {
                            _cidadeAtual = _cidadeController.text.trim().isEmpty
                                ? 'Taubaté'
                                : _cidadeController.text.trim();
                          });
                          Navigator.pop(ctx);
                          _solicitarBriefingInicial();
                        },
                        child: const Text('Atualizar'),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _construirBotaoModo(String id, String label, IconData icon) {
    final ativo = _modoSelecionado == id;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        avatar: Icon(icon, size: 15, color: ativo ? Colors.black : const Color(0xFF00E5FF)),
        label: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: ativo ? Colors.black : Colors.white,
          ),
        ),
        selected: ativo,
        selectedColor: const Color(0xFF00E5FF),
        backgroundColor: const Color(0xFF0F1929),
        side: BorderSide(color: ativo ? const Color(0xFF00E5FF) : Colors.white24),
        onSelected: (_) {
          setState(() {
            _modoSelecionado = (ativo && id != 'normal') ? 'normal' : id;
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF080F1C),
        elevation: 0,
        title: Row(
          children: [
            ScaleTransition(
              scale: Tween(begin: 0.9, end: 1.1).animate(_pulseController),
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _falando
                      ? Colors.greenAccent
                      : _ouvindoManual
                          ? Colors.redAccent
                          : const Color(0xFF00E5FF),
                  boxShadow: const [BoxShadow(color: Color(0xFF00E5FF), blurRadius: 8)],
                ),
              ),
            ),
            const SizedBox(width: 10),
            const Text(
              'B.E.L.I.N.H.A',
              style: TextStyle(
                color: Color(0xFF00E5FF),
                fontWeight: FontWeight.bold,
                letterSpacing: 2,
                fontSize: 17,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Atualizar Clima e Notícias',
            icon: const Icon(Icons.refresh, color: Color(0xFF00E5FF)),
            onPressed: _carregando ? null : _solicitarBriefingInicial,
          ),
          IconButton(
            tooltip: 'Configurações',
            icon: const Icon(Icons.settings, color: Color(0xFF00E5FF)),
            onPressed: _abrirConfiguracoes,
          ),
        ],
      ),
      drawer: Drawer(
        backgroundColor: const Color(0xFF080F1C),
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
                    onPressed: _novaConversa,
                    icon: const Icon(Icons.add),
                    label: const Text('Nova Conversa', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ),
              const Divider(color: Colors.white12),
              Expanded(
                child: ListView.builder(
                  itemCount: _sessoes.length,
                  itemBuilder: (ctx, i) {
                    final s = _sessoes[i];
                    final selecionada = i == _sessaoAtualIndex;
                    return ListTile(
                      selected: selecionada,
                      selectedTileColor: const Color(0xFF00E5FF).withOpacity(0.15),
                      leading: const Icon(Icons.chat_bubble_outline, color: Color(0xFF00E5FF), size: 18),
                      title: Text(
                        s.titulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14),
                      ),
                      subtitle: Text('${s.mensagens.length} mensagens', style: const TextStyle(fontSize: 11)),
                      onTap: () {
                        setState(() => _sessaoAtualIndex = i);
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
      body: Column(
        children: [
          if (_carregando)
            const LinearProgressIndicator(
              color: Color(0xFF00E5FF),
              backgroundColor: Color(0xFF0B1320),
              minHeight: 2,
            ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(12),
              itemCount: _sessaoAtual.mensagens.length,
              itemBuilder: (ctx, idx) {
                final m = _sessaoAtual.mensagens[idx];
                final isUser = m.autor == 'usuario';
                return Align(
                  alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    padding: const EdgeInsets.all(12),
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.84),
                    decoration: BoxDecoration(
                      color: isUser ? const Color(0xFF102A43) : const Color(0xFF0D1726),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isUser ? const Color(0xFF00E5FF).withOpacity(0.5) : Colors.white12,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (m.modo != 'normal')
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              'MODO: ${m.modo.toUpperCase()}',
                              style: const TextStyle(
                                color: Color(0xFF00E5FF),
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1,
                              ),
                            ),
                          ),
                        if (m.imagemEnviada != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: _aplicarFiltroVisual(
                                Image.memory(m.imagemEnviada!, height: 190, fit: BoxFit.cover),
                                m.modo,
                              ),
                            ),
                          ),
                        if (m.imagemGerada != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.memory(m.imagemGerada!, height: 230, fit: BoxFit.cover),
                            ),
                          ),
                        SelectableText(
                          m.texto,
                          style: const TextStyle(fontSize: 14.5, height: 1.38, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (_imagemPendente != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              color: const Color(0xFF0B1320),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: _aplicarFiltroVisual(
                      Image.memory(_imagemPendente!, width: 54, height: 54, fit: BoxFit.cover),
                      _modoSelecionado,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Imagem pronta (${_modoSelecionado.toUpperCase()})',
                      style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.redAccent),
                    onPressed: () => setState(() => _imagemPendente = null),
                  ),
                ],
              ),
            ),
          Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            color: const Color(0xFF080F1C),
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _construirBotaoModo('normal', 'NORMAL', Icons.visibility),
                _construirBotaoModo('termico', 'TÉRMICO', Icons.thermostat),
                _construirBotaoModo('raiox', 'RAIO-X', Icons.grid_on),
                _construirBotaoModo('medir', 'MEDIR', Icons.straighten),
                _construirBotaoModo('especular', 'ESPECULAR', Icons.architecture),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
            color: const Color(0xFF080F1C),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Câmera',
                  icon: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                  onPressed: () => _selecionarImagem(ImageSource.camera),
                ),
                IconButton(
                  tooltip: 'Galeria',
                  icon: const Icon(Icons.photo_library, color: Color(0xFF00E5FF)),
                  onPressed: () => _selecionarImagem(ImageSource.gallery),
                ),
                Expanded(
                  child: TextField(
                    controller: _textController,
                    onSubmitted: (_) => _enviarMensagem(),
                    decoration: InputDecoration(
                      hintText: _ouvindoManual ? 'Ouvindo...' : 'Comando ou pergunta...',
                      filled: true,
                      fillColor: const Color(0xFF0F1929),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: _alternarMicrofoneManual,
                  child: CircleAvatar(
                    radius: 21,
                    backgroundColor: _ouvindoManual ? Colors.redAccent : const Color(0xFF00E5FF),
                    child: Icon(
                      _ouvindoManual ? Icons.stop : Icons.mic,
                      color: Colors.black,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () => _enviarMensagem(),
                  child: const CircleAvatar(
                    radius: 21,
                    backgroundColor: Color(0xFF00B8D4),
                    child: Icon(Icons.send, color: Colors.black, size: 19),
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
