import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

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
  bool _ouvindo = false;
  bool _emVigilia = false;
  bool _vigiliaAtiva = true;
  bool _processando = false;
  bool _falando = false;

  String _statusTexto = 'INICIALIZANDO SISTEMAS...';
  String _ultimaFala = 'Aguardando conexão com o núcleo, Senhor.';
  String _textoAoVivo = '';
  Uint8List? _imagemGerada;
  String? _fotoSelecionadaB64;
  Uint8List? _fotoSelecionadaBytes;

  late AnimationController _animController;
  Timer? _timerVigilia;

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
    await Permission.microphone.request();
    await _configurarVoz();
    await _garantirSpeechInicializado();
    _iniciarMonitorVigilia();
    await Future.delayed(const Duration(milliseconds: 500));
    await _iniciarBelinha();
  }

  Future<bool> _garantirSpeechInicializado() async {
    if (_speechPronto) return true;
    try {
      _speechPronto = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            setState(() {
              _ouvindo = false;
              _emVigilia = false;
            });
          }
        },
        onError: (erro) {
          if (!mounted) return;
          setState(() {
            _ouvindo = false;
            _emVigilia = false;
          });
        },
      );
    } catch (_) {
      _speechPronto = false;
    }
    return _speechPronto;
  }

  void _iniciarMonitorVigilia() {
    _timerVigilia?.cancel();
    _timerVigilia = Timer.periodic(const Duration(milliseconds: 1800), (timer) {
      if (!mounted) return;
      if (_vigiliaAtiva && !_falando && !_processando && !_ouvindo && !_emVigilia) {
        _iniciarEscutaVigilia();
      }
    });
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
          _statusTexto = _vigiliaAtiva
              ? 'MODO VIGÍLIA ("EI, BELINHA")'
              : 'AGUARDANDO COMANDO, SENHOR';
        });
      }
    });
    _tts.setErrorHandler((msg) {
      if (mounted) setState(() => _falando = false);
    });
  }

  Future<void> _pararEscutaAtual() async {
    if (_speech.isListening || _ouvindo || _emVigilia) {
      try {
        await _speech.stop();
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _ouvindo = false;
        _emVigilia = false;
      });
    }
  }

  Future<void> _falar(String texto) async {
    if (texto.isEmpty) return;
    await _pararEscutaAtual();
    if (mounted) {
      setState(() {
        _ultimaFala = texto;
        _textoAoVivo = '';
        _statusTexto = 'B.E.L.I.N.H.A FALANDO...';
        _falando = true;
      });
    }
    await _tts.stop();
    await _tts.speak(texto);
  }

  Future<void> _iniciarBelinha() async {
    await _enviarParaServidor('', evento: 'app_aberto');
  }

  String _extrairComandoAposWakeWord(String frase) {
    final lower = frase.toLowerCase().trim();
    final gatilhos = [
      'ei belinha',
      'ei, belinha',
      'hey belinha',
      'oi belinha',
      'e belinha',
      'ai belinha',
      'belinha',
    ];
    for (final g in gatilhos) {
      final idx = lower.indexOf(g);
      if (idx != -1) {
        final resto = frase.substring(idx + g.length).replaceFirst(RegExp(r'^[,\s.!?:;-]+'), '').trim();
        return resto;
      }
    }
    return '';
  }

  bool _contemWakeWord(String frase) {
    final lower = frase.toLowerCase();
    return lower.contains('belinha') ||
        lower.contains('ei belinha') ||
        lower.contains('e belinha') ||
        lower.contains('ai belinha') ||
        lower.contains('hey belinha');
  }

  Future<void> _iniciarEscutaVigilia() async {
    if (!_vigiliaAtiva || _falando || _processando || _ouvindo || _emVigilia) return;
    if (_speech.isListening) return;

    final ok = await _garantirSpeechInicializado();
    if (!ok || !mounted) return;

    setState(() {
      _emVigilia = true;
      _statusTexto = 'MODO VIGÍLIA ("EI, BELINHA")';
    });

    try {
      await _speech.listen(
        localeId: 'pt_BR',
        listenFor: const Duration(seconds: 20),
        pauseFor: const Duration(seconds: 3),
        onResult: (resultado) async {
          if (!mounted) return;
          final texto = resultado.recognizedWords.trim();
          if (texto.isEmpty) return;

          if (_contemWakeWord(texto)) {
            setState(() {
              _textoAoVivo = texto;
              _statusTexto = 'ESCUTANDO, SENHOR...';
            });

            if (resultado.finalResult) {
              setState(() => _emVigilia = false);
              final comando = _extrairComandoAposWakeWord(texto);
              if (comando.isNotEmpty) {
                setState(() => _textoAoVivo = '');
                await _enviarParaServidor(comando, evento: 'conversa');
              } else {
                await _falar('Pois não, Senhor?');
                await Future.delayed(const Duration(milliseconds: 250));
                await _ativarMicrofoneDireto();
              }
            }
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _emVigilia = false);
    }
  }

  Future<void> _ativarMicrofoneDireto() async {
    await _pararEscutaAtual();
    await Future.delayed(const Duration(milliseconds: 200));

    final ok = await _garantirSpeechInicializado();
    if (!ok || !mounted) {
      if (mounted) setState(() => _statusTexto = 'PERMISSÃO DE MICROFONE NEGADA');
      return;
    }

    setState(() {
      _ouvindo = true;
      _emVigilia = false;
      _textoAoVivo = '';
      _statusTexto = 'ESCUTANDO, SENHOR...';
    });

    try {
      await _speech.listen(
        localeId: 'pt_BR',
        listenFor: const Duration(seconds: 30),
        pauseFor: const Duration(seconds: 3),
        onResult: (resultado) {
          if (!mounted) return;
          final textoFalado = resultado.recognizedWords.trim();
          setState(() {
            _textoAoVivo = textoFalado;
          });

          if (resultado.finalResult) {
            setState(() => _ouvindo = false);
            if (textoFalado.isNotEmpty) {
              _enviarParaServidor(textoFalado, evento: 'conversa');
            } else {
              setState(() {
                _textoAoVivo = '';
                _statusTexto = _vigiliaAtiva
                    ? 'MODO VIGÍLIA ("EI, BELINHA")'
                    : 'AGUARDANDO COMANDO, SENHOR';
              });
            }
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _ouvindo = false);
    }
  }

  Future<void> _enviarParaServidor(String mensagem, {String evento = 'conversa'}) async {
    await _pararEscutaAtual();

    final String? fotoParaEnviar = _fotoSelecionadaB64;

    if (mounted) {
      setState(() {
        _processando = true;
        _textoAoVivo = '';
        _fotoSelecionadaB64 = null;
        _fotoSelecionadaBytes = null;
        _statusTexto = evento == 'app_aberto'
            ? 'CONECTANDO AO NÚCLEO...'
            : 'PROCESSANDO DADOS...';
      });
    }

    for (int tentativa = 1; tentativa <= 2; tentativa++) {
      try {
        final resposta = await http
            .post(
              Uri.parse(_servidorUrl),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'texto': mensagem,
                'evento': evento,
                'imagem_base64': fotoParaEnviar,
              }),
            )
            .timeout(const Duration(seconds: 55));

        if (resposta.statusCode == 200) {
          final dados = jsonDecode(utf8.decode(resposta.bodyBytes));
          final String respostaTexto = dados['resposta'] ?? '';
          final String? imgBase64 = dados['imagem_base64'];

          if (mounted) {
            setState(() {
              _processando = false;
              if (imgBase64 != null && imgBase64.isNotEmpty) {
                _imagemGerada = base64Decode(imgBase64);
              }
            });
          }

          await _falar(respostaTexto);
          return;
        }
      } catch (_) {
        if (tentativa == 1 && mounted) {
          setState(() {
            _statusTexto = 'DESPERTANDO SERVIDOR, AGUARDE...';
          });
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
    if ((texto.isEmpty && _fotoSelecionadaB64 == null) || _processando) return;
    _textoController.clear();
    FocusScope.of(context).unfocus();
    _enviarParaServidor(texto, evento: 'conversa');
  }

  Future<void> _escolherImagem(ImageSource origem) async {
    try {
      final XFile? arquivo = await _picker.pickImage(
        source: origem,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 80,
      );
      if (arquivo != null) {
        final bytes = await arquivo.readAsBytes();
        setState(() {
          _fotoSelecionadaBytes = bytes;
          _fotoSelecionadaB64 = base64Encode(bytes);
          _statusTexto = 'IMAGEM CARREGADA, SENHOR';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _statusTexto = 'NÃO FOI POSSÍVEL ABRIR A IMAGEM');
      }
    }
  }

  void _mostrarOpcoesFoto() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0A192F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
              title: const Text('Tirar foto com a câmera', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _escolherImagem(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library, color: Color(0xFF00FFAA)),
              title: const Text('Escolher imagem da galeria / arquivo', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _escolherImagem(ImageSource.gallery);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _alternarMicrofone() async {
    if (_falando) {
      await _tts.stop();
      setState(() => _falando = false);
    }

    if (_ouvindo) {
      final textoCapturado = _textoAoVivo.trim();
      await _pararEscutaAtual();
      if (textoCapturado.isNotEmpty) {
        _enviarParaServidor(textoCapturado, evento: 'conversa');
      } else {
        setState(() {
          _statusTexto = _vigiliaAtiva
              ? 'MODO VIGÍLIA ("EI, BELINHA")'
              : 'AGUARDANDO COMANDO, SENHOR';
        });
      }
    } else {
      await _ativarMicrofoneDireto();
    }
  }

  @override
  void dispose() {
    _timerVigilia?.cancel();
    _animController.dispose();
    _textoController.dispose();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool escutaAtiva = _ouvindo || _textoAoVivo.isNotEmpty;
    final Color corPrincipal = escutaAtiva
        ? const Color(0xFF00FFAA)
        : (_falando ? const Color(0xFF00E5FF) : const Color(0xFF0099CC));

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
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
                    onTap: () async {
                      setState(() => _vigiliaAtiva = !_vigiliaAtiva);
                      if (!_vigiliaAtiva) {
                        await _pararEscutaAtual();
                        setState(() => _statusTexto = 'VIGÍLIA PAUSADA');
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: _vigiliaAtiva ? const Color(0xFF00FFAA).withOpacity(0.15) : Colors.transparent,
                        border: Border.all(
                          color: _vigiliaAtiva ? const Color(0xFF00FFAA) : corPrincipal.withOpacity(0.5),
                        ),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        _vigiliaAtiva ? 'EI, BELINHA: ON' : 'EI, BELINHA: OFF',
                        style: TextStyle(
                          color: _vigiliaAtiva ? const Color(0xFF00FFAA) : corPrincipal,
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              Text(
                _statusTexto,
                style: TextStyle(
                  color: corPrincipal.withOpacity(0.85),
                  fontSize: 12,
                  letterSpacing: 1.8,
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
                                child: Icon(Icons.pets, size: 80, color: corPrincipal),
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

              if (_textoAoVivo.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00FFAA).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF00FFAA).withOpacity(0.5)),
                  ),
                  child: Text(
                    _textoAoVivo,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFF00FFAA),
                      fontSize: 13.5,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),

              if (_fotoSelecionadaBytes != null)
                Stack(
                  children: [
                    Container(
                      height: 105,
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF00FFAA), width: 2),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.memory(_fotoSelecionadaBytes!, fit: BoxFit.cover),
                      ),
                    ),
                    Positioned(
                      right: 4,
                      top: 4,
                      child: GestureDetector(
                        onTap: () => setState(() {
                          _fotoSelecionadaBytes = null;
                          _fotoSelecionadaB64 = null;
                        }),
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Colors.black87,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.close, color: Colors.white, size: 20),
                        ),
                      ),
                    ),
                  ],
                ),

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
                constraints: const BoxConstraints(maxHeight: 125),
                padding: const EdgeInsets.all(14),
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
                      fontSize: 14.5,
                      height: 1.4,
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 12),

              Row(
                children: [
                  GestureDetector(
                    onTap: _processando ? null : _mostrarOpcoesFoto,
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF0A192F),
                        border: Border.all(color: corPrincipal.withOpacity(0.6), width: 1.8),
                      ),
                      child: Icon(Icons.camera_alt_rounded, color: corPrincipal, size: 22),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A192F),
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(color: corPrincipal.withOpacity(0.5)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _textoController,
                              style: const TextStyle(color: Colors.white, fontSize: 14),
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _enviarTextoDigitado(),
                              decoration: InputDecoration(
                                hintText: _fotoSelecionadaB64 != null
                                    ? 'Pergunte sobre a imagem...'
                                    : 'Digite um comando...',
                                hintStyle: TextStyle(
                                  color: Colors.white.withOpacity(0.45),
                                  fontSize: 13.5,
                                ),
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: _processando ? null : _enviarTextoDigitado,
                            icon: Icon(Icons.send_rounded, color: corPrincipal),
                            tooltip: 'Enviar comando',
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: _processando ? null : _alternarMicrofone,
                    child: Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _ouvindo ? const Color(0xFF00FFAA) : const Color(0xFF0A192F),
                        border: Border.all(color: corPrincipal, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: corPrincipal.withOpacity(0.35),
                            blurRadius: 15,
                          ),
                        ],
                      ),
                      child: Icon(
                        _ouvindo ? Icons.mic : Icons.mic_none,
                        size: 26,
                        color: _ouvindo ? Colors.black : corPrincipal,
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
