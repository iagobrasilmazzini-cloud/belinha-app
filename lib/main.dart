import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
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
        scaffoldBackgroundColor: const Color(0xFF0A0E17),
      ),
      home: const TelaPrincipal(),
    );
  }
}

class TelaPrincipal extends StatefulWidget {
  const TelaPrincipal({super.key});

  @override
  State<TelaPrincipal> createState() => _TelaPrincipalState();
}

class _TelaPrincipalState extends State<TelaPrincipal> with SingleTickerProviderStateMixin {
  final String serverUrl = "https://belinha-cerebro.onrender.com/conversar";
  final FlutterTts _tts = FlutterTts();
  final stt.SpeechToText _speech = stt.SpeechToText();
  final TextEditingController _textController = TextEditingController();

  bool _isSpeaking = false;
  bool _isListening = false;
  bool _isLoading = false;
  String _statusTexto = "Inicializando sistemas...";
  String _ultimaResposta = "";
  String? _imagemBase64;
  double _mouthOpen = 0.0;
  Timer? _mouthTimer;

  @override
  void initState() {
    super.initState();
    _inicializarSistema();
  }

  Future<void> _inicializarSistema() async {
    await Permission.microphone.request();
    await _tts.setLanguage("pt-BR");
    await _tts.setSpeechRate(0.52);
    await _tts.setPitch(1.08);

    _tts.setStartHandler(() {
      setState(() {
        _isSpeaking = true;
        _statusTexto = "B.E.L.I.N.H.A falando...";
      });
      _iniciarAnimacaoBoca();
    });

    _tts.setCompletionHandler(() {
      _pararAnimacaoBoca();
      setState(() {
        _isSpeaking = false;
        _statusTexto = "Aguardando suas ordens, Senhor.";
      });
    });

    await _speech.initialize();
    await _enviarComando("", evento: "app_aberto");
  }

  void _iniciarAnimacaoBoca() {
    _mouthTimer?.cancel();
    _mouthTimer = Timer.periodic(const Duration(milliseconds: 120), (timer) {
      if (mounted && _isSpeaking) {
        setState(() {
          _mouthOpen = Random().nextDouble();
        });
      }
    });
  }

  void _pararAnimacaoBoca() {
    _mouthTimer?.cancel();
    if (mounted) {
      setState(() {
        _mouthOpen = 0.0;
      });
    }
  }

  Future<void> _enviarComando(String texto, {String evento = "conversa"}) async {
    await _tts.stop();
    setState(() {
      _isLoading = true;
      _statusTexto = evento == "app_aberto"
          ? "Conectando ao servidor e buscando notícias..."
          : "Processando solicitação, Senhor...";
    });

    try {
      final response = await http.post(
        Uri.parse(serverUrl),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"texto": texto, "evento": evento}),
      ).timeout(const Duration(seconds: 75));

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final respostaTexto = data["resposta"] ?? "Sem resposta.";
        final imgB64 = data["imagem_base64"];

        setState(() {
          _isLoading = false;
          _ultimaResposta = respostaTexto;
          _imagemBase64 = imgB64;
        });

        await _tts.speak(respostaTexto);
      } else {
        setState(() {
          _isLoading = false;
          _statusTexto = "Erro no servidor: ${response.statusCode}";
        });
      }
    } catch (e) {
      setState(() {
        _isLoading = false;
        _statusTexto = "Servidor despertando... Tente novamente em instantes.";
      });
    }
  }

  void _alternarMicrofone() async {
    if (_isListening) {
      await _speech.stop();
      setState(() {
        _isListening = false;
        _statusTexto = "Aguardando suas ordens, Senhor.";
      });
    } else {
      await _tts.stop();
      bool available = await _speech.initialize();
      if (available) {
        setState(() {
          _isListening = true;
          _statusTexto = "Ouvindo o Senhor...";
        });
        _speech.listen(
          localeId: "pt_BR",
          onResult: (result) {
            if (result.finalResult) {
              setState(() {
                _isListening = false;
              });
              _enviarComando(result.recognizedWords);
            }
          },
        );
      }
    }
  }

  @override
  void dispose() {
    _mouthTimer?.cancel();
    _tts.stop();
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          "B.E.L.I.N.H.A",
          style: TextStyle(
            letterSpacing: 4,
            fontWeight: FontWeight.bold,
            color: Color(0xFF00E5FF),
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 210,
              height: 210,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF111A2E),
                border: Border.all(
                  color: _isSpeaking
                      ? const Color(0xFF00E5FF)
                      : (_isListening ? Colors.amberAccent : const Color(0xFF007799)),
                  width: _isSpeaking ? 4 : 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF00E5FF).withOpacity(_isSpeaking ? 0.45 : 0.15),
                    blurRadius: 25,
                    spreadRadius: 4,
                  ),
                ],
              ),
              child: CustomPaint(
                painter: BelinhaDogPainter(
                  mouthOpen: _mouthOpen,
                  isListening: _isListening,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _statusTexto,
              style: const TextStyle(
                color: Color(0xFF00E5FF),
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.only(top: 8.0),
                child: SizedBox(
                  width: 150,
                  child: LinearProgressIndicator(
                    color: Color(0xFF00E5FF),
                    backgroundColor: Color(0xFF111A2E),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  children: [
                    if (_imagemBase64 != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFF00E5FF), width: 2),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Image.memory(
                            base64Decode(_imagemBase64!),
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    if (_ultimaResposta.isNotEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFF111A2E),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFF1E2D4A)),
                        ),
                        child: Text(
                          _ultimaResposta,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            height: 1.4,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12.0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: "Digite uma ordem ao sistema...",
                        hintStyle: const TextStyle(color: Colors.white54),
                        filled: true,
                        fillColor: const Color(0xFF111A2E),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(25),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                      ),
                      onSubmitted: (val) {
                        if (val.trim().isNotEmpty) {
                          _enviarComando(val.trim());
                          _textController.clear();
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: _alternarMicrofone,
                    child: CircleAvatar(
                      radius: 26,
                      backgroundColor: _isListening ? Colors.redAccent : const Color(0xFF00E5FF),
                      child: Icon(
                        _isListening ? Icons.mic : Icons.mic_none,
                        color: const Color(0xFF0A0E17),
                        size: 28,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class BelinhaDogPainter extends CustomPainter {
  final double mouthOpen;
  final bool isListening;

  BelinhaDogPainter({required this.mouthOpen, required this.isListening});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;

    final whiteFur = Paint()..color = const Color(0xFFF5F5F5);
    final brownSpot = Paint()..color = const Color(0xFF6D4C41);
    final darkNose = Paint()..color = const Color(0xFF212121);
    final eyePaint = Paint()..color = const Color(0xFF1A1A1A);
    final eyeShine = Paint()..color = Colors.white;
    final tonguePaint = Paint()..color = const Color(0xFFFF6F91);

    final earOffset = isListening ? -6.0 : 0.0;

    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx - 52, cy - 10 + earOffset), width: 32, height: 68),
      brownSpot,
    );
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx + 52, cy - 10 + earOffset), width: 32, height: 68),
      whiteFur,
    );

    canvas.drawCircle(Offset(cx, cy), 56, whiteFur);

    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx - 24, cy - 14), width: 34, height: 30),
      brownSpot,
    );

    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx + 28, cy + 18), width: 24, height: 20),
      brownSpot,
    );

    canvas.drawCircle(Offset(cx - 22, cy - 12), 7, eyePaint);
    canvas.drawCircle(Offset(cx - 20, cy - 14), 2.5, eyeShine);

    canvas.drawCircle(Offset(cx + 22, cy - 12), 7, eyePaint);
    canvas.drawCircle(Offset(cx + 24, cy - 14), 2.5, eyeShine);

    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy + 16), width: 38, height: 28),
      whiteFur,
    );

    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy + 8), width: 16, height: 11),
      darkNose,
    );

    final mouthHeight = 4.0 + (mouthOpen * 16.0);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, cy + 25 + (mouthOpen * 4)), width: 20, height: mouthHeight),
      darkNose,
    );

    if (mouthOpen > 0.25) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(cx, cy + 28 + (mouthOpen * 5)), width: 12, height: mouthHeight * 0.7),
        tonguePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant BelinhaDogPainter oldDelegate) {
    return oldDelegate.mouthOpen != mouthOpen || oldDelegate.isListening != isListening;
  }
}

