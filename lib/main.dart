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

  bool _ouvindo = false;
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
    await Future.delayed(const Duration(milliseconds: 800));
    await _iniciarBelinha();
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
          _statusTexto = 'AGUARDANDO COMANDO, SENHOR';
        });
      }
    });
    _tts.setErrorHandler((msg) {
      if (mounted) setState(() => _falando = false);
    });
  }

  Future<void> _falar(String texto) async {
    if (texto.isEmpty) return;
    if (mounted) {
      setState(() {
        _ultimaFala = texto;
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
            _imagemSelecionada = bytes;
            _statusTexto = 'IMAGEM CARREGADA, SENHOR';
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _statusTexto = 'ERRO AO ACESSAR IMAGEM';
        });
      }
    }
  }

  void _abrirSeletorImagem() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0A192F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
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
                  title: const Text('Escolher imagem da galeria', style: TextStyle(color: Colors.white)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _escolherImagem(ImageSource.gallery);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _enviarParaServidor(String mensagem, {String evento = 'conversa'}) async {
    final Uint8List? fotoParaEnviar = _imagemSelecionada;

    if (mounted) {
      setState(() {
        _processando = true;
        _imagemSelecionada = null;
        _statusTexto = evento == 'app_aberto'
            ? 'CONECTANDO AO NÚCLEO...'
            : (fotoParaEnviar != null ? 'ANALISANDO IMAGEM...' : 'PROCESSANDO DADOS...');
      });
    }

    final Map<String, dynamic> corpo = {
      'texto': mensagem,
      'evento': evento,
    };
    if (fotoParaEnviar != null) {
      corpo['imagem_base64'] = base64Encode(fotoParaEnviar);
    }

    for (int tentativa = 1; tentativa <= 2; tentativa++) {
      try {
        final resposta = await http
            .post(
              Uri.parse(_servidorUrl),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(corpo),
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
    if ((texto.isEmpty && _imagemSelecionada == null) || _processando) return;
    _textoController.clear();
    FocusScope.of(context).unfocus();
    _enviarParaServidor(texto, evento: 'conversa');
  }

  Future<void> _alternarMicrofone() async {
    if (_falando) {
      await _tts.stop();
      setState(() => _falando = false);
    }

    if (!_ouvindo) {
      bool disponivel = await _speech.initialize(
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            if (mounted) setState(() => _ouvindo = false);
          }
        },
        onError: (erro) {
          if (mounted) {
            setState(() {
              _ouvindo = false;
              _statusTexto = 'ERRO NO MICROFONE';
            });
          }
        },
      );

      if (disponivel) {
        setState(() {
          _ouvindo = true;
          _statusTexto = 'ESCUTANDO, SENHOR...';
        });

        _speech.listen(
          localeId: 'pt_BR',
          onResult: (resultado) {
            if (resultado.finalResult) {
              setState(() => _ouvindo = false);
              final textoFalado = resultado.recognizedWords.trim();
              if (textoFalado.isNotEmpty || _imagemSelecionada != null) {
                _enviarParaServidor(textoFalado, evento: 'conversa');
              }
            }
          },
        );
      }
    } else {
      await _speech.stop();
      setState(() {
        _ouvindo = false;
        _statusTexto = 'AGUARDANDO COMANDO, SENHOR';
      });
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    _textoController.dispose();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color corPrincipal = _ouvindo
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
                      letterSpacing: 2.5,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      border: Border.all(color: corPrincipal.withOpacity(0.5)),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _processando ? 'ONLINE • BUSCANDO' : 'ONLINE',
                      style: TextStyle(color: corPrincipal, fontSize: 11),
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

              if (_imagemSelecionada != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0A192F),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF00FFAA)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.memory(
                          _imagemSelecionada!,
                          width: 38,
                          height: 38,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'Imagem pronta para análise',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () => setState(() => _imagemSelecionada = null),
                        child: const Icon(Icons.close, color: Colors.redAccent, size: 20),
                      ),
                    ],
                  ),
                ),

              Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A192F),
                        borderRadius: BorderRadius.circular(28),
                        border: Border.all(color: corPrincipal.withOpacity(0.5)),
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: _processando ? null : _abrirSeletorImagem,
                            icon: Icon(Icons.camera_alt_rounded, color: corPrincipal),
                            tooltip: 'Enviar foto ou câmera',
                          ),
                          Expanded(
                            child: TextField(
                              controller: _textoController,
                              style: const TextStyle(color: Colors.white, fontSize: 14),
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _enviarTextoDigitado(),
                              decoration: InputDecoration(
                                hintText: 'Digite ou envie uma foto...',
                                hintStyle: TextStyle(
                                  color: Colors.white.withOpacity(0.45),
                                  fontSize: 13.5,
                                ),
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 6,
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
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: _processando ? null : _alternarMicrofone,
                    child: Container(
                      width: 56,
                      height: 56,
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
