import 'dart:async';
import 'dart:convert';
import 'dart:math';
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
        scaffoldBackgroundColor: const Color(0xFF070B14),
        primaryColor: const Color(0xFF00E5FF),
      ),
      home: const TelaPrincipalBelinha(),
    );
  }
}

class TelaPrincipalBelinha extends StatefulWidget {
  const TelaPrincipalBelinha({super.key});

  @override
  State<TelaPrincipalBelinha> createState() => _TelaPrincipalBelinhaState();
}

class _TelaPrincipalBelinhaState extends State<TelaPrincipalBelinha>
    with SingleTickerProviderStateMixin {
  final String serverUrl = 'https://belinha-cerebro.onrender.com/conversar';

  late stt.SpeechToText _speech;
  late FlutterTts _tts;
  late AnimationController _animController;

  bool _ouvindo = false;
  bool _falando = false;
  bool _processando = false;
  String _statusTexto = 'INICIALIZANDO SISTEMAS...';
  String _ultimaFala = '';
  String? _imagemBase64;

  @override
  void initState() {
    super.initState();
    _speech = stt.SpeechToText();
    _tts = FlutterTts();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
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
    await _enviarParaServidor('', evento: 'app_aberto', tentativas: 2);
  }

  Future<void> _enviarParaServidor(String texto,
      {String evento = 'conversa', int tentativas = 1}) async {
    setState(() {
      _processando = true;
      _statusTexto = evento == 'app_aberto'
          ? 'SINCRONIZANDO NOTÍCIAS DO DIA...'
          : 'PROCESSANDO DADOS...';
    });

    for (int i = 0; i < tentativas; i++) {
      try {
        final response = await http
            .post(
              Uri.parse(serverUrl),
              headers: {
                'Content-Type': 'application/json; charset=UTF-8',
                'Accept': 'application/json',
              },
              body: jsonEncode({
                'texto': texto,
                'evento': evento,
              }),
            )
            .timeout(const Duration(seconds: 90));

        if (response.statusCode == 200) {
          final dados = jsonDecode(utf8.decode(response.bodyBytes));
          final respostaTexto =
              dados['resposta'] ?? 'Comando processado, Senhor.';
          final imgB64 = dados['imagem_base64'];

          setState(() {
            _imagemBase64 = imgB64;
            _processando = false;
          });

          await _falar(respostaTexto);
          return;
        } else {
          if (i == tentativas - 1) {
            setState(() {
              _processando = false;
              _statusTexto = 'ERRO HTTP ${response.statusCode}';
              _ultimaFala = 'Erro ${response.statusCode}: ${response.body}';
            });
          }
        }
      } on TimeoutException {
        if (i == tentativas - 1) {
          setState(() {
            _processando = false;
            _statusTexto = 'TEMPO ESGOTADO (TIMEOUT)';
            _ultimaFala =
                'O servidor demorou mais de 90 segundos para responder. Toque no microfone para tentar novamente.';
          });
        }
      } catch (e) {
        if (i == tentativas - 1) {
          setState(() {
            _processando = false;
            _statusTexto = 'FALHA DE REDE';
            _ultimaFala = 'Detalhe técnico da conexão: $e';
          });
        } else {
          await Future.delayed(const Duration(seconds: 3));
        }
      }
    }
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
        onError: (error) {
          if (mounted) {
            setState(() {
              _ouvindo = false;
              _statusTexto = 'ERRO NO MICROFONE: ${error.errorMsg}';
            });
          }
        },
      );

      if (disponivel) {
        setState(() {
          _ouvindo = true;
          _statusTexto = 'OUVINDO, SENHOR...';
        });

        String textoCapturado = '';
        await _speech.listen(
          localeId: 'pt_BR',
          onResult: (result) {
            textoCapturado = result.recognizedWords;
            setState(() => _ultimaFala = 'Você: $textoCapturado');
            if (result.finalResult && textoCapturado.isNotEmpty) {
              setState(() => _ouvindo = false);
              _enviarParaServidor(textoCapturado);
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
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Container(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.2),
              radius: 1.1,
              colors: [Color(0xFF0E1D33), Color(0xFF050810)],
            ),
          ),
          child: Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'B.E.L.I.N.H.A',
                          style: TextStyle(
                            color: Color(0xFF00E5FF),
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 4,
                          ),
                        ),
                        Text(
                          'SISTEMA DE ASSISTÊNCIA PESSOAL',
                          style: TextStyle(
                            color: Colors.white54,
                            fontSize: 10,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: const Color(0xFF00E5FF).withOpacity(0.5)),
                        borderRadius: BorderRadius.circular(20),
                        color: const Color(0xFF00E5FF).withOpacity(0.1),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.circle,
                              color: Colors.greenAccent, size: 8),
                          SizedBox(width: 6),
                          Text('ONLINE',
                              style: TextStyle(
                                  fontSize: 10, color: Colors.greenAccent)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                _statusTexto,
                style: const TextStyle(
                  color: Color(0xFF00E5FF),
                  fontSize: 12,
                  letterSpacing: 2,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                flex: 5,
                child: Center(
                  child: AnimatedBuilder(
                    animation: _animController,
                    builder: (context, child) {
                      double aberturaBoca = _falando
                          ? (0.2 + _animController.value * 0.8)
                          : 0.0;
                      double pulso = (_falando || _ouvindo || _processando)
                          ? (1.0 + _animController.value * 0.04)
                          : 1.0;
                      return Transform.scale(
                        scale: pulso,
                        child: CustomPaint(
                          size: const Size(240, 240),
                          painter: CachorroAvatarPainter(
                            aberturaBoca: aberturaBoca,
                            ouvindo: _ouvindo,
                            processando: _processando,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (_imagemBase64 != null)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: const Color(0xFF00E5FF), width: 1.5),
                      ),
                      child: Image.memory(
                        base64Decode(_imagemBase64!),
                        height: 160,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
              Expanded(
                flex: 3,
                child: Container(
                  width: double.infinity,
                  margin:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: const Color(0xFF00E5FF).withOpacity(0.25)),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      _ultimaFala.isEmpty
                          ? 'Conectando ao núcleo central...'
                          : _ultimaFala,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 24, top: 8),
                child: GestureDetector(
                  onTap: _alternarMicrofone,
                  child: Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _ouvindo
                          ? Colors.redAccent.withOpacity(0.25)
                          : const Color(0xFF00E5FF).withOpacity(0.15),
                      border: Border.all(
                        color: _ouvindo
                            ? Colors.redAccent
                            : const Color(0xFF00E5FF),
                        width: 2.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: (_ouvindo
                                  ? Colors.redAccent
                                  : const Color(0xFF00E5FF))
                              .withOpacity(0.4),
                          blurRadius: 20,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: Icon(
                      _ouvindo ? Icons.stop_rounded : Icons.mic_rounded,
                      color:
                          _ouvindo ? Colors.redAccent : const Color(0xFF00E5FF),
                      size: 36,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CachorroAvatarPainter extends CustomPainter {
  final double aberturaBoca;
  final bool ouvindo;
  final bool processando;

  CachorroAvatarPainter({
    required this.aberturaBoca,
    required this.ouvindo,
    required this.processando,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    final auraPaint = Paint()
      ..color = (ouvindo ? Colors.redAccent : const Color(0xFF00E5FF))
          .withOpacity(0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.drawCircle(center, 112, auraPaint);

    final brancoPelo = Paint()..color = const Color(0xFFF5F5F7);
    final marromMancha = Paint()..color = const Color(0xFF6D432B);
    final marromEscuro = Paint()..color = const Color(0xFF4A2B18);
    final focinhoPreto = Paint()..color = const Color(0xFF1E1E24);
    final linguaRosa = Paint()..color = const Color(0xFFFF6B8B);

    final orelhaEsq = Path()
      ..moveTo(center.dx - 55, center.dy - 40)
      ..quadraticBezierTo(
          center.dx - 95, center.dy - 20, center.dx - 75, center.dy + 35)
      ..quadraticBezierTo(
          center.dx - 50, center.dy + 20, center.dx - 45, center.dy - 10)
      ..close();
    canvas.drawPath(orelhaEsq, marromMancha);

    final orelhaDir = Path()
      ..moveTo(center.dx + 55, center.dy - 40)
      ..quadraticBezierTo(
          center.dx + 95, center.dy - 20, center.dx + 75, center.dy + 35)
      ..quadraticBezierTo(
          center.dx + 50, center.dy + 20, center.dx + 45, center.dy - 10)
      ..close();
    canvas.drawPath(orelhaDir, marromEscuro);

    canvas.drawOval(
      Rect.fromCenter(
          center: Offset(center.dx, center.dy + 5), width: 135, height: 145),
      brancoPelo,
    );

    canvas.drawOval(
      Rect.fromCenter(
          center: Offset(center.dx - 32, center.dy - 15), width: 46, height: 42),
      marromMancha,
    );

    canvas.drawOval(
      Rect.fromCenter(
          center: Offset(center.dx + 42, center.dy + 22), width: 34, height: 30),
      marromMancha,
    );

    final olhoPaint = Paint()..color = const Color(0xFF1A1412);
    final brilhoOlho = Paint()..color = Colors.white;
    canvas.drawCircle(Offset(center.dx - 28, center.dy - 14), 10, olhoPaint);
    canvas.drawCircle(Offset(center.dx - 25, center.dy - 17), 3.5, brilhoOlho);

    canvas.drawCircle(Offset(center.dx + 28, center.dy - 14), 10, olhoPaint);
    canvas.drawCircle(Offset(center.dx + 31, center.dy - 17), 3.5, brilhoOlho);

    canvas.drawOval(
      Rect.fromCenter(
          center: Offset(center.dx, center.dy + 26), width: 64, height: 48),
      Paint()..color = Colors.white,
    );

    canvas.drawOval(
      Rect.fromCenter(
          center: Offset(center.dx, center.dy + 14), width: 24, height: 16),
      focinhoPreto,
    );

    if (aberturaBoca > 0.05) {
      double alturaBoca = 6 + (aberturaBoca * 20);
      canvas.drawOval(
        Rect.fromCenter(
            center: Offset(center.dx, center.dy + 38),
            width: 28,
            height: alturaBoca),
        Paint()..color = const Color(0xFF3A1218),
      );
      if (aberturaBoca > 0.4) {
        canvas.drawOval(
          Rect.fromCenter(
              center: Offset(center.dx, center.dy + 42),
              width: 16,
              height: alturaBoca * 0.6),
          linguaRosa,
        );
      }
    } else {
      final sorriso = Paint()
        ..color = focinhoPreto.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCenter(
            center: Offset(center.dx, center.dy + 30), width: 30, height: 16),
        0.1 * pi,
        0.8 * pi,
        false,
        sorriso,
      );
    }

    canvas.drawArc(
      Rect.fromCenter(
          center: Offset(center.dx, center.dy + 68), width: 70, height: 22),
      0.1 * pi,
      0.8 * pi,
      false,
      Paint()
        ..color = const Color(0xFF00E5FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
  }

  @override
  bool shouldRepaint(covariant CachorroAvatarPainter oldDelegate) {
    return oldDelegate.aberturaBoca != aberturaBoca ||
        oldDelegate.ouvindo != ouvindo ||
        oldDelegate.processando != processando;
  }
}
