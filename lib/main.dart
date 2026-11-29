import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:image_picker/image_picker.dart';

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
        scaffoldBackgroundColor: const Color(0xFF040B14),
      ),
      home: const TelaJarvis(),
    );
  }
}

class TelaJarvis extends StatefulWidget {
  const TelaJarvis({super.key});

  @override
  State<TelaJarvis> createState() => _TelaJarvisState();
}

class _TelaJarvisState extends State<TelaJarvis> with SingleTickerProviderStateMixin {
  final String _servidorUrl = 'https://belinha-cerebro.onrender.com/conversar';

  final stt.SpeechToText _speech = stt.SpeechToText();
  final FlutterTts _tts = FlutterTts();
  final TextEditingController _textoController = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  bool _speechPronto = false;
  bool _escutaContinuaAtiva = true;
  bool _ouvindoAtivamente = false;
  bool _aguardandoComandoPosWake = false;
  bool _processando = false;
  bool _falando = false;

  String _statusTexto = 'INICIALIZANDO SISTEMAS...';
  String _ultimaFala = 'Aguardando conexão com o núcleo, Senhor.';
  Uint8List? _imagemGerada;
  Uint8List? _imagemSelecionada;

  late AnimationController _animController;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat(reverse: true);

    _inicializarTudo();
  }

  Future<void> _inicializarTudo() async {
    await _configurarVoz();
    await _inicializarSpeech();
    await Future.delayed(const Duration(milliseconds: 600));
    await _iniciarBelinha();
  }

  Future<void> _inicializarSpeech() async {
    try {
      _speechPronto = await _speech.initialize(
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            if (mounted) {
              setState(() => _ouvindoAtivamente = false);
              if (_escutaContinuaAtiva && !_falando && !_processando) {
                Future.delayed(const Duration(milliseconds: 500), () {
                  if (mounted && _escutaContinuaAtiva && !_falando && !_processando && !_speech.isListening) {
                    _iniciarCicloEscuta();
                  }
                });
              }
            }
          }
        },
        onError: (_) {
          if (mounted) {
            setState(() => _ouvindoAtivamente = false);
            if (_escutaContinuaAtiva && !_falando && !_processando) {
              Future.delayed(const Duration(seconds: 2), () {
                if (mounted && _escutaContinuaAtiva && !_falando && !_processando && !_speech.isListening) {
                  _iniciarCicloEscuta();
                }
              });
            }
          }
        },
      );
    } catch (_) {
      _speechPronto = false;
    }
  }

  Future<void> _configurarVoz() async {
    await _tts.awaitSpeakCompletion(true);
    await _tts.setLanguage('pt-BR');
    await _tts.setSpeechRate(0.54);
    await _tts.setPitch(1.08);

    _tts.setStartHandler(() {
      if (mounted) setState(() => _falando = true);
    });
    _tts.setCompletionHandler(() {
      if (mounted) {
        setState(() {
          _falando = false;
          _statusTexto = _escutaContinuaAtiva
              ? 'MODO VIGÍLIA: DIGA "EI, BELINHA"'
              : 'AGUARDANDO COMANDO, SENHOR';
        });
        if (_escutaContinuaAtiva) {
          Future.delayed(const Duration(milliseconds: 450), () {
            if (mounted && _escutaContinuaAtiva && !_falando && !_processando) {
              _iniciarCicloEscuta();
            }
          });
        }
      }
    });
    _tts.setErrorHandler((_) {
      if (mounted) setState(() => _falando = false);
    });
  }

  Future<void> _falar(String texto) async {
    if (texto.isEmpty) return;
    if (_speech.isListening) {
      await _speech.stop();
    }
    if (mounted) {
      setState(() {
        _ultimaFala = texto;
        _statusTexto = 'B.E.L.I.N.H.A FALANDO...';
        _falando = true;
        _ouvindoAtivamente = false;
      });
    }
    await _tts.stop();
    await _tts.speak(texto);
  }

  Future<void> _iniciarBelinha() async {
    await _enviarParaServidor('', evento: 'app_aberto');
  }

  String _extrairComandoWakeWord(String fraseBruta) {
    final lower = fraseBruta.toLowerCase().trim();
    final gatilhos = [
      'ei belinha',
      'ei, belinha',
      'oi belinha',
      'oi, belinha',
      'olá belinha',
      'ola belinha',
      'ok belinha',
      'belinha',
    ];

    for (final g in gatilhos) {
      if (lower == g) {
        return '__SO_CHAMOU__';
      }
      if (lower.startsWith('$g ')) {
        return fraseBruta.substring(g.length).replaceFirst(RegExp(r'^[,.:;!?\s]+'), '').trim();
      }
      final idx = lower.indexOf(g);
      if (idx != -1) {
        final depois = fraseBruta.substring(idx + g.length).replaceFirst(RegExp(r'^[,.:;!?\s]+'), '').trim();
        return depois.isNotEmpty ? depois : '__SO_CHAMOU__';
      }
    }
    return '';
  }

  Future<void> _iniciarCicloEscuta({bool forcarComandoDireto = false}) async {
    if (!_speechPronto) {
      await _inicializarSpeech();
    }
    if (!_speechPronto || _falando || _processando) return;

    if (forcarComandoDireto) {
      _aguardandoComandoPosWake = true;
    }

    if (mounted) {
      setState(() {
        _ouvindoAtivamente = true;
        _statusTexto = _aguardandoComandoPosWake
            ? 'ESCUTANDO SEU COMANDO, SENHOR...'
            : 'VIGÍLIA ATIVA • DIGA "EI, BELINHA"';
      });
    }

    try {
      await _speech.listen(
        localeId: 'pt_BR',
        listenFor: const Duration(seconds: 25),
        pauseFor: const Duration(seconds: 3),
        onResult: (resultado) {
          if (!resultado.finalResult) return;

          final falado = resultado.recognizedWords.trim();
          if (mounted) setState(() => _ouvindoAtivamente = false);

          if (falado.isEmpty) return;

          if (_aguardandoComandoPosWake) {
            _aguardandoComandoPosWake = false;
            _enviarParaServidor(falado, evento: 'conversa');
            return;
          }

          final comando = _extrairComandoWakeWord(falado);
          if (comando == '__SO_CHAMOU__') {
            _aguardandoComandoPosWake = true;
            _falar('Pois não, Senhor?').then((_) {
              if (mounted && _escutaContinuaAtiva) {
                _iniciarCicloEscuta(forcarComandoDireto: true);
              }
            });
          } else if (comando.isNotEmpty) {
            _enviarParaServidor(comando, evento: 'conversa');
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _ouvindoAtivamente = false);
    }
  }

  Future<void> _alternarVigilia() async {
    if (_falando) {
      await _tts.stop();
      setState(() => _falando = false);
    }

    setState(() {
      _escutaContinuaAtiva = !_escutaContinuaAtiva;
      _aguardandoComandoPosWake = false;
    });

    if (_escutaContinuaAtiva) {
      await _iniciarCicloEscuta();
    } else {
      await _speech.stop();
      setState(() {
        _ouvindoAtivamente = false;
        _statusTexto = 'VIGÍLIA PAUSADA • TOQUE PARA OUVIR';
      });
    }
  }

  Future<void> _ativarEscutaImediata() async {
    if (_falando) {
      await _tts.stop();
      setState(() => _falando = false);
    }
    if (_speech.isListening) {
      await _speech.stop();
    }
    await _iniciarCicloEscuta(forcarComandoDireto: true);
  }

  Future<void> _escolherImagem() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0A192F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'SELECIONAR FONTE VISUAL',
                style: TextStyle(
                  color: Color(0xFF00E5FF),
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 14),
              ListTile(
                leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFF00FFAA)),
                title: const Text('Tirar foto com a câmera', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  _capturarImagem(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF00E5FF)),
                title: const Text('Escolher da galeria / arquivos', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  _capturarImagem(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _capturarImagem(ImageSource origem) async {
    try {
      final XFile? arquivo = await _picker.pickImage(
        source: origem,
        maxWidth: 1024,
        imageQuality: 80,
      );
      if (arquivo != null) {
        final bytes = await arquivo.readAsBytes();
        if (mounted) {
          setState(() {
            _imagemSelecionada = bytes;
            _statusTexto = 'IMAGEM CARREGADA • ENVIE OU FALE SUA PERGUNTA';
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => _statusTexto = 'NÃO FOI POSSÍVEL ABRIR A CÂMERA');
      }
    }
  }

  Future<void> _enviarParaServidor(String mensagem, {String evento = 'conversa'}) async {
    if (_speech.isListening) {
      await _speech.stop();
    }

    final Uint8List? fotoParaEnviar = _imagemSelecionada;

    if (mounted) {
      setState(() {
        _processando = true;
        _ouvindoAtivamente = false;
        _imagemSelecionada = null;
        _statusTexto = evento == 'app_aberto'
            ? 'CONECTANDO AO NÚCLEO...'
            : (fotoParaEnviar != null ? 'ANALISANDO IMAGEM...' : 'PROCESSANDO DADOS...');
      });
    }

    final String? imgB64 = fotoParaEnviar != null ? base64Encode(fotoParaEnviar) : null;

    for (int tentativa = 1; tentativa <= 2; tentativa++) {
      try {
        final resposta = await http
            .post(
              Uri.parse(_servidorUrl),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'texto': mensagem,
                'evento': evento,
                'imagem_base64': imgB64,
              }),
            )
            .timeout(const Duration(seconds: 55));

        if (resposta.statusCode == 200) {
          final dados = jsonDecode(utf8.decode(resposta.bodyBytes));
          final String respostaTexto = dados['resposta'] ?? '';
          final String? imgGeradaB64 = dados['imagem_base64'];

          if (mounted) {
            setState(() {
              _processando = false;
              if (imgGeradaB64 != null && imgGeradaB64.isNotEmpty) {
                _imagemGerada = base64Decode(imgGeradaB64);
              }
            });
          }

          await _falar(respostaTexto);
          return;
        }
      } catch (_) {
        if (tentativa == 1 && mounted) {
          setState(() => _statusTexto = 'DESPERTANDO SERVIDOR, AGUARDE...');
          await Future.delayed(const Duration(seconds: 3));
        }
      }
    }

    if (mounted) {
      setState(() {
        _processando = false;
        _statusTexto = 'FALHA NA CONEXÃO';
      });
    }
    await _falar('Senhor, não consegui alcançar meus servidores no momento. Tente novamente em instantes.');
  }

  void _enviarTextoDigitado() {
    final texto = _textoController.text.trim();
    if ((texto.isEmpty && _imagemSelecionada == null) || _processando) return;
    _textoController.clear();
    FocusScope.of(context).unfocus();
    _enviarParaServidor(texto, evento: 'conversa');
  }

  @override
  void dispose() {
    _animController.dispose();
    _textoController.dispose();
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color corPrincipal = _aguardandoComandoPosWake
        ? const Color(0xFF00FFAA)
        : (_falando
            ? const Color(0xFF00E5FF)
            : (_escutaContinuaAtiva ? const Color(0xFF00B8D4) : const Color(0xFF546E7A)));

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'B.E.L.I.N.H.A // OS',
                    style: TextStyle(
                      color: corPrincipal,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 2.2,
                    ),
                  ),
                  GestureDetector(
                    onTap: _alternarVigilia,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: _escutaContinuaAtiva
                            ? const Color(0xFF00FFAA).withOpacity(0.12)
                            : Colors.transparent,
                        border: Border.all(
                          color: _escutaContinuaAtiva
                              ? const Color(0xFF00FFAA)
                              : Colors.white30,
                        ),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _escutaContinuaAtiva ? Icons.hearing : Icons.hearing_disabled,
                            size: 13,
                            color: _escutaContinuaAtiva ? const Color(0xFF00FFAA) : Colors.white54,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _escutaContinuaAtiva ? 'EI, BELINHA: ON' : 'EI, BELINHA: OFF',
                            style: TextStyle(
                              color: _escutaContinuaAtiva ? const Color(0xFF00FFAA) : Colors.white54,
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 10),

              Text(
                _statusTexto,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: corPrincipal.withOpacity(0.9),
                  fontSize: 11.5,
                  letterSpacing: 1.6,
                ),
              ),

              const Spacer(),

              AnimatedBuilder(
                animation: _animController,
                builder: (context, child) {
                  final double pulso = _falando
                      ? (1.0 + _animController.value * 0.08)
                      : (1.0 + _animController.value * 0.03);
                  return Transform.scale(
                    scale: pulso,
                    child: Container(
                      width: 185,
                      height: 185,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: corPrincipal, width: 3),
                        boxShadow: [
                          BoxShadow(
                            color: corPrincipal.withOpacity(_falando ? 0.55 : 0.25),
                            blurRadius: _falando ? 35 : 18,
                            spreadRadius: _falando ? 6 : 2,
                          ),
                        ],
                      ),
                      child: ClipOval(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.asset(
                              'assets/belinha.png',
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                color: const Color(0xFF0A192F),
                                child: Icon(Icons.pets, size: 75, color: corPrincipal),
                              ),
                            ),
                            Container(
                              decoration: BoxDecoration(
                                gradient: RadialGradient(
                                  colors: [
                                    Colors.transparent,
                                    corPrincipal.withOpacity(0.22),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),

              const Spacer(),

              if (_imagemGerada != null)
                Container(
                  height: 140,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: corPrincipal),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: Image.memory(_imagemGerada!, fit: BoxFit.cover),
                  ),
                ),

              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 130),
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A192F).withOpacity(0.85),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: corPrincipal.withOpacity(0.35)),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    _ultimaFala,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      height: 1.4,
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 10),

              if (_imagemSelecionada != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A192F),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF00FFAA)),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.memory(_imagemSelecionada!, width: 42, height: 42, fit: BoxFit.cover),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Foto pronta! Envie ou diga sua pergunta',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.redAccent, size: 20),
                        onPressed: () => setState(() => _imagemSelecionada = null),
                      ),
                    ],
                  ),
                ),

              Row(
                children: [
                  GestureDetector(
                    onTap: _processando ? null : _escolherImagem,
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF0A192F),
                        border: Border.all(color: corPrincipal.withOpacity(0.7), width: 2),
                      ),
                      child: Icon(Icons.camera_alt_rounded, color: corPrincipal, size: 22),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A192F),
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: corPrincipal.withOpacity(0.5)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _textoController,
                              style: const TextStyle(color: Colors.white, fontSize: 13.5),
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _enviarTextoDigitado(),
                              decoration: InputDecoration(
                                hintText: 'Digite ou diga "Ei, Belinha"...',
                                hintStyle: TextStyle(
                                  color: Colors.white.withOpacity(0.45),
                                  fontSize: 12.5,
                                ),
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: _processando ? null : _enviarTextoDigitado,
                            icon: Icon(Icons.send_rounded, color: corPrincipal, size: 21),
                            tooltip: 'Enviar comando',
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: _processando ? null : _ativarEscutaImediata,
                    child: Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _aguardandoComandoPosWake
                            ? const Color(0xFF00FFAA)
                            : const Color(0xFF0A192F),
                        border: Border.all(color: corPrincipal, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: corPrincipal.withOpacity(0.35),
                            blurRadius: 12,
                          ),
                        ],
                      ),
                      child: Icon(
                        _ouvindoAtivamente ? Icons.mic : Icons.mic_none,
                        size: 25,
                        color: _aguardandoComandoPosWake ? Colors.black : corPrincipal,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
