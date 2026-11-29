import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';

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

  bool _ouvindo = false;
  bool _processando = false;
  bool _falando = false;
  String _statusTexto = 'INICIALIZANDO SISTEMAS...';
  String _ultimaFala = 'Aguardando conexão com o núcleo, Senhor.';
  Uint8List? _imagemGerada;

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

  Future<void> _enviarParaServidor(String mensagem, {String evento = 'conversa'}) async {
    if (mounted) {
      setState(() {
        _processando = true;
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
    if (texto.isEmpty || _processando) return;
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
              if (textoFalado.isNotEmpty) {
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
                      width: 195,
                      height: 195,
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
                  height: 150,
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
                constraints: const BoxConstraints(maxHeight: 135),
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

              const SizedBox(height: 14),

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
                          Expanded(
                            child: TextField(
                              controller: _textoController,
                              style: const TextStyle(color: Colors.white, fontSize: 14),
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _enviarTextoDigitado(),
                              decoration: InputDecoration(
                                hintText: 'Digite um comando para a Belinha...',
                                hintStyle: TextStyle(
                                  color: Colors.white.withOpacity(0.45),
                                  fontSize: 13.5,
                                ),
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 18,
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
                  const SizedBox(width: 12),
                  GestureDetector(
                    onTap: _processando ? null : _alternarMicrofone,
                    child: Container(
                      width: 58,
                      height: 58,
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
                        size: 28,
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
