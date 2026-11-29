import 'dart:async';
import 'dart:convert';
import 'dart:io';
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

  bool _speechInicializado = false;
  bool _vigiliaAtiva = true;
  bool _escutandoVigilia = false;
  bool _escutandoComando = false;
  bool _processando = false;
  bool _falando = false;

  String _statusTexto = 'INICIALIZANDO SISTEMAS...';
  String _ultimaFala = 'Aguardando conexão com o núcleo, Senhor.';
  Uint8List? _imagemGerada;
  Uint8List? _imagemSelecionadaBytes;
  String? _imagemSelecionadaBase64;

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
    await _configurarVoz();
    await _inicializarSpeech();
    _iniciarMonitorVigilia();
    await Future.delayed(const Duration(milliseconds: 600));
    await _iniciarBelinha();
  }

  Future<void> _inicializarSpeech() async {
    try {
      _speechInicializado = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            setState(() {
              _escutandoVigilia = false;
              _escutandoComando = false;
              if (!_falando && !_processando) {
                _statusTexto = _vigiliaAtiva
                    ? 'MODO VIGÍLIA ("EI, BELINHA")'
                    : 'AGUARDANDO COMANDO, SENHOR';
              }
            });
          }
        },
        onError: (erro) {
          if (!mounted) return;
          setState(() {
            _escutandoVigilia = false;
            _escutandoComando = false;
          });
        },
      );
    } catch (_) {
      _speechInicializado = false;
    }
  }

  void _iniciarMonitorVigilia() {
    _timerVigilia?.cancel();
    _timerVigilia = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      if (!mounted) return;
      if (_vigiliaAtiva &&
          !_falando &&
          !_processando &&
          !_escutandoComando &&
          !_escutandoVigilia &&
          !_speech.isListening) {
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

  Future<void> _pararQualquerEscuta() async {
    try {
      if (_speech.isListening) {
        await _speech.stop();
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _escutandoVigilia = false;
        _escutandoComando = false;
      });
    }
  }

  Future<void> _falar(String texto) async {
    if (texto.isEmpty) return;
    await _pararQualquerEscuta();
    if (mounted) {
      setState(() {
        _ultimaFala = texto;
        _statusTexto = 'B.E.L.I.N.H.A FALANDO...';
        _falando = true;
      });
    }
    await _tts.stop();
    await _tts.speak(texto);
    if (mounted) {
      setState(() {
        _falando = false;
        _statusTexto = _vigiliaAtiva
            ? 'MODO VIGÍLIA ("EI, BELINHA")'
            : 'AGUARDANDO COMANDO, SENHOR';
      });
    }
  }

  String? _extrairComandoAposWakeWord(String textoReconhecido) {
    final lower = textoReconhecido.toLowerCase().trim();
    final gatilhos = [
      'ei belinha',
      'ei, belinha',
      'e belinha',
      'ai belinha',
      'hey belinha',
      'oi belinha',
      'belinha',
    ];

    for (final g in gatilhos) {
      final idx = lower.indexOf(g);
      if (idx != -1) {
        final resto = textoReconhecido.substring(idx + g.length).replaceFirst(RegExp(r'^[,\s\.\!\?]+'), '').trim();
        return resto;
      }
    }
    return null;
  }

  Future<void> _iniciarEscutaVigilia() async {
    if (!_speechInicializado) {
      await _inicializarSpeech();
    }
    if (!_speechInicializado || _falando || _processando || _escutandoComando) return;

    try {
      if (mounted) {
        setState(() {
          _escutandoVigilia = true;
          _statusTexto = 'MODO VIGÍLIA ("EI, BELINHA")';
        });
      }

      await _speech.listen(
        localeId: 'pt_BR',
        listenFor: const Duration(seconds: 25),
        pauseFor: const Duration(seconds: 3),
        partialResults: true,
        cancelOnError: false,
        onResult: (resultado) async {
          if (!mounted) return;
          final reconhecido = resultado.recognizedWords.trim();
          if (reconhecido.isEmpty) return;

          final comandoApos = _extrairComandoAposWakeWord(reconhecido);
          if (comandoApos != null) {
            if (mounted) {
              setState(() {
                _statusTexto = 'BELINHA ATIVADA! ESCUTANDO...';
              });
            }

            if (resultado.finalResult) {
              await _pararQualquerEscuta();
              if (comandoApos.isNotEmpty) {
                _enviarParaServidor(comandoApos, evento: 'conversa');
              } else {
                await _falar('Pois não, Senhor?');
                await _iniciarEscutaComandoDireto();
              }
            }
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _escutandoVigilia = false);
    }
  }

  Future<void> _iniciarEscutaComandoDireto() async {
    await _pararQualquerEscuta();
    if (_falando) {
      await _tts.stop();
      if (mounted) setState(() => _falando = false);
    }

    if (!_speechInicializado) {
      await _inicializarSpeech();
    }
    if (!_speechInicializado) return;

    if (mounted) {
      setState(() {
        _escutandoComando = true;
        _statusTexto = 'ESCUTANDO COMANDO, SENHOR...';
      });
    }

    await _speech.listen(
      localeId: 'pt_BR',
      listenFor: const Duration(seconds: 20),
      pauseFor: const Duration(seconds: 3),
      partialResults: false,
      onResult: (resultado) async {
        if (resultado.finalResult) {
          await _pararQualquerEscuta();
          final textoFalado = resultado.recognizedWords.trim();
          if (textoFalado.isNotEmpty) {
            _enviarParaServidor(textoFalado, evento: 'conversa');
          }
        }
      },
    );
  }

  Future<void> _iniciarBelinha() async {
    await _enviarParaServidor('', evento: 'app_aberto');
  }

  Future<void> _enviarParaServidor(String mensagem, {String evento = 'conversa'}) async {
    await _pararQualquerEscuta();

    final String? imgParaEnviar = _imagemSelecionadaBase64;
    if (mounted) {
      setState(() {
        _processando = true;
        _imagemSelecionadaBytes = null;
        _imagemSelecionadaBase64 = null;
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
                'imagem_base64': imgParaEnviar,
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
    if ((texto.isEmpty && _imagemSelecionadaBase64 == null) || _processando) return;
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
        if (mounted) {
          setState(() {
            _imagemSelecionadaBytes = bytes;
            _imagemSelecionadaBase64 = base64Encode(bytes);
            _statusTexto = 'IMAGEM PRONTA PARA ANÁLISE';
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => _statusTexto = 'ERRO AO ABRIR CÂMERA/IMAGEM');
      }
    }
  }

  void _abrirMenuImagem() {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      _escolherImagem(ImageSource.gallery);
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0A192F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt, color: Color(0xFF00E5FF)),
                title: const Text('Tirar foto agora', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  _escolherImagem(ImageSource.camera);
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library, color: Color(0xFF00FFAA)),
                title: const Text('Escolher da galeria', style: TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  _escolherImagem(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _alternarVigilia() async {
    final novoEstado = !_vigiliaAtiva;
    setState(() {
      _vigiliaAtiva = novoEstado;
      _statusTexto = novoEstado
          ? 'MODO VIGÍLIA ("EI, BELINHA")'
          : 'VIGÍLIA PAUSADA';
    });
    if (!novoEstado) {
      await _pararQualquerEscuta();
    } else {
      await _iniciarEscutaVigilia();
    }
  }

  Future<void> _alternarMicrofoneManual() async {
    if (_escutandoComando) {
      await _pararQualquerEscuta();
      return;
    }
    await _iniciarEscutaComandoDireto();
  }

  @override
  void dispose() {
    _timerVigilia?.cancel();
    _animController.dispose();
    _textoController.dispose();
    _tts.stop();
    _speech.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool ouvidoAtivo = _escutandoComando || _statusTexto.contains('ATIVADA');
    final Color corPrincipal = ouvidoAtivo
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
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 2.2,
                    ),
                  ),
                  GestureDetector(
                    onTap: _alternarVigilia,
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

              const SizedBox(height: 10),

              Text(
                _statusTexto,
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
                            color: corPrincipal.withOpacity(_falando || ouvidoAtivo ? 0.55 : 0.25),
                            blurRadius: _falando || ouvidoAtivo ? 35 : 18,
                            spreadRadius: _falando || ouvidoAtivo ? 6 : 2,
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

              if (_imagemGerada != null)
                Container(
                  height: 140,
                  margin: const EdgeInsets.only(bottom: 10),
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

              const SizedBox(height: 10),

              if (_imagemSelecionadaBytes != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A192F),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF00FFAA)),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(
                          _imagemSelecionadaBytes!,
                          width: 44,
                          height: 44,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Foto anexada. Envie ou fale sua pergunta.',
                          style: TextStyle(color: Colors.white70, fontSize: 12),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.redAccent, size: 20),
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

              Row(
                children: [
                  GestureDetector(
                    onTap: _processando ? null : _abrirMenuImagem,
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF0A192F),
                        border: Border.all(color: corPrincipal.withOpacity(0.7), width: 1.8),
                      ),
                      child: Icon(Icons.camera_alt_outlined, color: corPrincipal, size: 22),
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
                                hintText: 'Digite ou diga "Ei Belinha"...',
                                hintStyle: TextStyle(
                                  color: Colors.white.withOpacity(0.45),
                                  fontSize: 13,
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
                    onTap: _processando ? null : _alternarMicrofoneManual,
                    child: Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _escutandoComando ? const Color(0xFF00FFAA) : const Color(0xFF0A192F),
                        border: Border.all(color: corPrincipal, width: 2.2),
                        boxShadow: [
                          BoxShadow(
                            color: corPrincipal.withOpacity(0.35),
                            blurRadius: 15,
                          ),
                        ],
                      ),
                      child: Icon(
                        _escutandoComando ? Icons.mic : Icons.mic_none,
                        size: 25,
                        color: _escutandoComando ? Colors.black : corPrincipal,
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
