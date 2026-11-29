import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'api_config.dart';
import 'user_session_service.dart';

/// Resultado da análise da IA / Heurística
enum ResultadoAnalise {
  seguro,
  suspeito,
  naoSeguro,
  naoFoiPossivelAnalisar,
}

class ResultadoDetalhado {
  final ResultadoAnalise status;
  final String explicacao;
  final List<String> alertasEncontrados;

  ResultadoDetalhado({
    required this.status,
    required this.explicacao,
    this.alertasEncontrados = const [],
  });
}

class GolpeAnalyzerService {
  /// Lista de encurtadores de URL conhecidos
  static const List<String> _encurtadoresConhecidos = [
    'bit.ly',
    'tinyurl.com',
    't.co',
    'is.gd',
    'cutt.ly',
    'shorturl.at',
    'rb.gy',
    'wa.me',
    'linktr.ee',
    'goo.gl',
    'ow.ly',
    'buff.ly',
    'rebrand.ly',
  ];

  /// TLDs frequentemente associados a domínios de baixo custo / phishing
  static const List<String> _tldsSuspeitos = [
    '.xyz',
    '.top',
    '.site',
    '.online',
    '.tk',
    '.ml',
    '.ga',
    '.cf',
    '.gq',
    '.club',
    '.work',
    '.vip',
    '.biz',
    '.download',
    '.racing',
    '.space',
    '.tech',
    '.store',
    '.icu',
    '.fun',
    '.loan',
  ];

  /// Palavras-chave de bancos e marcas brasileiras frequentemente falsificadas
  static const List<String> _marcasSensives = [
    'banco',
    'bradesco',
    'santander',
    'itau',
    'caixa',
    'nubank',
    'bb.com',
    'bancodobrasil',
    'correios',
    'gov.br',
    'serasa',
    'magalu',
    'mercadolivre',
    'bradescartao',
    'sicredi',
    'sicoob',
    'inter',
    'c6bank',
    'pagseguro',
    'inss',
  ];

  /// Domínios oficiais legítimos conhecidos
  static const List<String> _dominiosOficiais = [
    'bradesco.com.br',
    'santander.com.br',
    'itau.com.br',
    'caixa.gov.br',
    'bb.com.br',
    'nubank.com.br',
    'correios.com.br',
    'gov.br',
    'serasa.com.br',
    'magazineluiza.com.br',
    'mercadolivre.com.br',
    'google.com',
    'google.com.br',
    'youtube.com',
    'facebook.com',
    'instagram.com',
    'whatsapp.com',
    'globo.com',
    'uol.com.br',
  ];

  /// Valida se o texto inserido é uma URL com formato válido
  static String? validarEFormatarUrl(String entrada) {
    final textoLimpo = entrada.trim();
    if (textoLimpo.isEmpty) return null;

    String urlParaTestar = textoLimpo;
    if (!urlParaTestar.startsWith('http://') && !urlParaTestar.startsWith('https://')) {
      urlParaTestar = 'https://$urlParaTestar';
    }

    try {
      final uri = Uri.parse(urlParaTestar);
      if (uri.hasAuthority && uri.host.isNotEmpty && uri.host.contains('.')) {
        return urlParaTestar;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// Realiza a análise heurística local da URL
  static ResultadoDetalhado analisarHeuristicaUrl(String rawUrl) {
    final formattedUrl = validarEFormatarUrl(rawUrl) ?? rawUrl;
    final Uri? uri = Uri.tryParse(formattedUrl);

    final List<String> alertas = [];
    bool isShortened = false;
    bool isIpHost = false;
    bool isSuspiciousTld = false;
    bool isImpersonatingBrand = false;
    bool isMissingHttps = false;
    bool isOfficialDomain = false;

    if (uri != null && uri.host.isNotEmpty) {
      final host = uri.host.toLowerCase();
      final scheme = uri.scheme.toLowerCase();

      if (scheme == 'http') {
        isMissingHttps = true;
        alertas.add('O site não utiliza conexão segura (HTTP em vez de HTTPS).');
      }

      for (final shortener in _encurtadoresConhecidos) {
        if (host == shortener || host.endsWith('.$shortener')) {
          isShortened = true;
          alertas.add('Link encurtado ($host) que oculta o destino real da página.');
          break;
        }
      }

      final ipRegExp = RegExp(r'^(\d{1,3}\.){3}\d{1,3}$');
      if (ipRegExp.hasMatch(host)) {
        isIpHost = true;
        alertas.add('O link utiliza um endereço numérico de IP diretamente.');
      }

      for (final tld in _tldsSuspeitos) {
        if (host.endsWith(tld)) {
          isSuspiciousTld = true;
          alertas.add('Extensão de domínio incomum ($tld), comumente usada para fraudes.');
          break;
        }
      }

      for (final official in _dominiosOficiais) {
        if (host == official || host.endsWith('.$official')) {
          isOfficialDomain = true;
          break;
        }
      }

      if (!isOfficialDomain) {
        for (final marca in _marcasSensives) {
          if (host.contains(marca)) {
            isImpersonatingBrand = true;
            alertas.add('O endereço tenta imitar o nome de uma instituição ("$marca"), mas não é o site oficial.');
            break;
          }
        }
      }
    } else {
      return ResultadoDetalhado(
        status: ResultadoAnalise.naoFoiPossivelAnalisar,
        explicacao: 'O link informado possui uma estrutura inválida. Verifique o endereço digitado.',
        alertasEncontrados: ['Endereço com formato inválido.'],
      );
    }

    if (isIpHost || (isImpersonatingBrand && isSuspiciousTld)) {
      return ResultadoDetalhado(
        status: ResultadoAnalise.naoSeguro,
        explicacao: 'Risco alto de golpe detectado! Este endereço apresenta fortes indícios de fraude ou falsificação de página oficial.',
        alertasEncontrados: alertas,
      );
    } else if (isShortened || isImpersonatingBrand || isSuspiciousTld || isMissingHttps) {
      return ResultadoDetalhado(
        status: ResultadoAnalise.suspeito,
        explicacao: 'Sinais suspeitos encontrados neste endereço. Evite clicar ou informar senhas e dados confidenciais.',
        alertasEncontrados: alertas,
      );
    } else if (isOfficialDomain) {
      return ResultadoDetalhado(
        status: ResultadoAnalise.seguro,
        explicacao: 'Este link pertence a um domínio oficial e legítimo reconhecido.',
        alertasEncontrados: ['Canal oficial verificado.'],
      );
    } else {
      return ResultadoDetalhado(
        status: ResultadoAnalise.naoFoiPossivelAnalisar,
        explicacao: 'Análise heurística inconclusiva. É necessária a confirmação da inteligência artificial para verificar o link.',
        alertasEncontrados: ['Aguardando análise detalhada da IA.'],
      );
    }
  }

  /// Faz a chamada HTTP para o proxy seguro do servidor
  static Future<http.Response> _postProxy(Map<String, dynamic> body, {int maxRetries = 2}) async {
    for (int tentativa = 0; tentativa < maxRetries; tentativa++) {
      try {
        final proxyUrl = await ApiConfig.instance.findWorkingBaseUrl();
        final url = '$proxyUrl/gemini_proxy.php';
        debugPrint('[GolpeAnalyzerService] Chamando proxy: $url');
        final response = await http.post(
          Uri.parse(url),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        ).timeout(const Duration(seconds: 35));

        if (response.statusCode == 429 && tentativa < maxRetries - 1) {
          debugPrint('[GolpeAnalyzerService] Erro 429 (Muitas requisições). Aguardando retry...');
          await Future.delayed(Duration(seconds: (tentativa + 1) * 2));
          continue;
        }

        return response;
      } catch (e) {
        debugPrint('[GolpeAnalyzerService] Falha na tentativa $tentativa: $e');
        if (tentativa == maxRetries - 1) rethrow;
      }
    }
    return http.Response('{"error": "timeout"}', 500);
  }

  /// Converte status retornado pelo servidor para enum local
  static ResultadoAnalise _statusFromString(String s) {
    switch (s.toUpperCase()) {
      case 'SEGURO':
        return ResultadoAnalise.seguro;
      case 'SUSPEITO':
        return ResultadoAnalise.suspeito;
      case 'GOLPE':
      case 'NAO_SEGURO':
        return ResultadoAnalise.naoSeguro;
      default:
        return ResultadoAnalise.naoFoiPossivelAnalisar;
    }
  }

  /// Trata falha de IA para links: se a heurística local já acusou perigo, avisa o perigo.
  static ResultadoDetalhado _tratarFalhaOuHeuristica(ResultadoDetalhado local, String motivoFalha) {
    if (local.status == ResultadoAnalise.naoSeguro || local.status == ResultadoAnalise.suspeito) {
      return ResultadoDetalhado(
        status: local.status,
        explicacao: '${local.explicacao} (Aviso: A verificação online falhou, mas identificamos esses riscos localmente).',
        alertasEncontrados: local.alertasEncontrados,
      );
    }

    return ResultadoDetalhado(
      status: ResultadoAnalise.naoFoiPossivelAnalisar,
      explicacao: '$motivoFalha Por segurança, evite clicar neste link ou fornecer qualquer informação pessoal.',
      alertasEncontrados: ['Análise online não pôde ser concluída.'],
    );
  }

  /// Analisa um link/URL para detectar golpes usando IA Gemini (via proxy do servidor)
  static Future<ResultadoDetalhado> analisarLink(String rawUrl) async {
    final urlLimpa = rawUrl.trim();
    if (urlLimpa.isEmpty) {
      return ResultadoDetalhado(
        status: ResultadoAnalise.naoFoiPossivelAnalisar,
        explicacao: 'Por favor, digite ou cole um endereço de link para que possamos analisar.',
        alertasEncontrados: ['Nenhum link foi informado.'],
      );
    }

    final urlValidada = validarEFormatarUrl(urlLimpa);
    if (urlValidada == null) {
      return ResultadoDetalhado(
        status: ResultadoAnalise.naoFoiPossivelAnalisar,
        explicacao: 'O link digitado não possui um formato válido (exemplo correto: site.com ou https://site.com).',
        alertasEncontrados: ['Formato de link inválido.'],
      );
    }

    // Heurística local prévia
    final analiseLocal = analisarHeuristicaUrl(urlValidada);

    final currentUserName = UserSessionService.instance.currentUser.name.trim();
    final nameInstruction = currentUserName.isNotEmpty
        ? "INSTRUÇÃO CRÍTICA DE IDENTIDADE: A pessoa que está usando este aplicativo chama-se '$currentUserName'. Dirija-se a ela exclusivamente como '$currentUserName' ou de forma acolhedora e direta (sem inventar outros nomes). NUNCA invente nomes como 'Dona Maria', 'Seu João', 'Dona Francisca' e NUNCA chame o usuário por nomes que apareçam no link ou no texto analisado."
        : "INSTRUÇÃO CRÍTICA DE IDENTIDADE: Dirija-se ao usuário de forma acolhedora, direta e neutra (ex: 'Atenção:', 'Cuidado:'). NUNCA invente nomes fictícios (como 'Dona Maria', 'Seu João', etc.) e NUNCA chame o usuário por nomes citados no conteúdo.";

    final prompt = '''
Você é um especialista em segurança digital focado em proteger idosos de golpes online no Brasil.
$nameInstruction

Analise a seguinte URL e determine com rigor se é segura, suspeita ou golpe:

URL para analisar: $urlValidada

Verifique cuidadosamente:
1. Domínio legítimo vs imitação de bancos (Itaú, Bradesco, Caixa, Banco do Brasil, Nubank, etc.), órgãos públicos (Gov.br, Receita, INSS, Correios) ou lojas conhecidas.
2. Uso de TLDs comumente associados a phishing (.xyz, .top, .site, .online, .tk, etc.).
3. Encurtadores de URL que escondem o destino real (bit.ly, tinyurl, etc.).
4. Termos no endereço como 'pix', 'resgate', 'bloqueio', 'seguro', 'atualizacao', 'indemnizacao'.
5. Uso de HTTP sem segurança.
6. Erros de digitação intencionais para enganar o usuário (typosquatting).

Responda OBRIGATORIAMENTE no seguinte formato estruturado (sem markdown, sem negrito, sem asteriscos):
STATUS: [SEGURO / SUSPEITO / GOLPE]
EXPLICACAO: [Explique em 1 a 2 frases simples, acolhedoras e diretas. NUNCA use nomes inventados]
ALERTAS: [Liste de 1 a 3 motivos curtos separados por vírgula, ou 'Nenhum' se seguro]
''';

    debugPrint('[GolpeAnalyzerService] Enviando link para proxy do servidor: $urlValidada');

    try {
      final response = await _postProxy({'tipo': 'link', 'prompt': prompt});
      debugPrint('[GolpeAnalyzerService] Resposta do proxy: ${response.statusCode}');

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        if (json['sucesso'] == true) {
          final statusIa = _statusFromString(json['status']?.toString() ?? '');
          final explicacao = json['explicacao']?.toString() ?? '';
          final alertasIa = (json['alertas'] as List?)
                  ?.map((e) => e.toString())
                  .where((e) => e.trim().isNotEmpty)
                  .toList() ??
              <String>[];

          ResultadoAnalise statusFinal = statusIa;
          final alertasUnicos = <String>{
            ...alertasIa,
            ...analiseLocal.alertasEncontrados.where((a) => !a.contains('Aguardando')),
          }.toList();

          if (analiseLocal.status == ResultadoAnalise.naoSeguro) {
            statusFinal = ResultadoAnalise.naoSeguro;
          } else if (analiseLocal.status == ResultadoAnalise.suspeito && statusFinal == ResultadoAnalise.seguro) {
            statusFinal = ResultadoAnalise.suspeito;
          }

          return ResultadoDetalhado(
            status: statusFinal,
            explicacao: _sanitizarSaudacao(explicacao, currentUserName),
            alertasEncontrados: alertasUnicos,
          );
        } else {
          debugPrint('[GolpeAnalyzerService] Proxy retornou erro: ${json['erro']}');
          return _tratarFalhaOuHeuristica(
            analiseLocal,
            'Serviço de análise temporariamente indisponível (código ${response.statusCode}).',
          );
        }
      } else {
        debugPrint('[GolpeAnalyzerService] Proxy retornou HTTP ${response.statusCode}: ${response.body}');
        return _tratarFalhaOuHeuristica(
          analiseLocal,
          'Serviço de análise temporariamente indisponível (código ${response.statusCode}).',
        );
      }
    } catch (e) {
      debugPrint('[GolpeAnalyzerService] Exceção ao chamar proxy: $e');
      return _tratarFalhaOuHeuristica(
        analiseLocal,
        'Não foi possível conectar ao serviço de análise. Verifique sua conexão com a internet.',
      );
    }
  }

  /// Analisa uma imagem (print/screenshot) para detectar golpes usando IA Gemini (via proxy).
  static Future<ResultadoDetalhado> analisarImagem(
    dynamic imagem, {
    String? nomeArquivo,
    String? mimeType,
  }) async {
    Uint8List bytes;
    String nome = nomeArquivo ?? 'imagem.jpg';
    String? tipoMime = mimeType;

    if (imagem is Uint8List) {
      bytes = imagem;
    } else if (imagem is File) {
      if (!imagem.existsSync()) {
        return ResultadoDetalhado(
          status: ResultadoAnalise.naoFoiPossivelAnalisar,
          explicacao: 'O arquivo de imagem selecionado não foi encontrado no dispositivo.',
          alertasEncontrados: ['Arquivo inexistente.'],
        );
      }
      bytes = await imagem.readAsBytes();
      nome = imagem.path;
    } else if (imagem != null && imagem.runtimeType.toString() == 'XFile') {
      try {
        bytes = await (imagem as dynamic).readAsBytes();
        nome = (imagem as dynamic).name ?? 'imagem.jpg';
        tipoMime = (imagem as dynamic).mimeType;
      } catch (e) {
        return ResultadoDetalhado(
          status: ResultadoAnalise.naoFoiPossivelAnalisar,
          explicacao: 'Não foi possível carregar os dados da imagem selecionada.',
          alertasEncontrados: ['Erro ao ler imagem: $e'],
        );
      }
    } else {
      return ResultadoDetalhado(
        status: ResultadoAnalise.naoFoiPossivelAnalisar,
        explicacao: 'Nenhuma imagem válida foi selecionada para análise.',
        alertasEncontrados: ['Imagem inválida ou não selecionada.'],
      );
    }

    final tamanhoBytes = bytes.length;
    if (tamanhoBytes == 0) {
      return ResultadoDetalhado(
        status: ResultadoAnalise.naoFoiPossivelAnalisar,
        explicacao: 'A imagem selecionada está vazia ou corrompida. Por favor, escolha outra foto.',
        alertasEncontrados: ['Arquivo de imagem vazio.'],
      );
    }

    if (tamanhoBytes > 12 * 1024 * 1024) {
      return ResultadoDetalhado(
        status: ResultadoAnalise.naoFoiPossivelAnalisar,
        explicacao: 'A imagem é muito grande (acima de 12MB). Por favor, tire uma captura de tela menor ou escolha outra foto.',
        alertasEncontrados: ['Tamanho de imagem excedido.'],
      );
    }

    final currentUserName = UserSessionService.instance.currentUser.name.trim();
    final nameInstruction = currentUserName.isNotEmpty
        ? "INSTRUÇÃO CRÍTICA DE IDENTIDADE: A pessoa que está usando este aplicativo chama-se '$currentUserName'. Dirija-se a ela exclusivamente como '$currentUserName' ou de forma acolhedora e direta (sem inventar outros nomes). NUNCA invente nomes como 'Dona Maria', 'Seu João', 'Dona Francisca' e NUNCA chame a pessoa por nenhum nome que apareça dentro do print, recibo ou mensagem analisada."
        : "INSTRUÇÃO CRÍTICA DE IDENTIDADE: Dirija-se ao usuário de forma acolhedora, direta e neutra (ex: 'Atenção:', 'Cuidado:'). NUNCA invente nomes fictícios (como 'Dona Maria', 'Seu João', etc.) e NUNCA chame a pessoa por nomes citados na imagem ou mensagem.";

    final prompt = '''
Você é um especialista em segurança digital focado em proteger idosos de golpes online no Brasil.
$nameInstruction

Analise com extrema atenção esta imagem (print de WhatsApp, SMS, rede social, recibo, fatura ou tela de celular) e avalie se há risco de golpe.

Procure por sinais clássicos de golpes:
1. Pedidos urgentes de dinheiro ou Pix (ex: "troquei de número", falso filho/parente pedindo ajuda).
2. Pedidos de senhas, códigos de confirmação recebidos por SMS ou fotos de cartões de banco.
3. Falsas mensagens de bancos alegando bloqueio de conta, tentativa de compra suspeita ou pedido para ligar para 0800 falso.
4. Falsas mensagens de órgãos públicos (INSS, Gov.br, Correios com taxa alfandegária falsa).
5. Promessas de dinheiro fácil, empréstimo liberado sem consulta, sorteios ou prêmios inesperados.
6. Links ou chaves Pix suspeitas exibidas na imagem.
7. Tom de urgência, desespero ou ameaça para fazer a vítima agir sem consultar ninguém.

ATENÇÃO CRÍTICA:
Se a imagem estiver totalmente preta/escura, cortada, ilegível, borrada ou não contiver nenhuma mensagem ou texto compreensível para avaliar, responda STATUS: INCONCLUSIVO e explique que a imagem não possui mensagem legível.

Responda OBRIGATORIAMENTE no seguinte formato estruturado (sem markdown, sem asteriscos):
STATUS: [SEGURO / SUSPEITO / GOLPE / INCONCLUSIVO]
EXPLICACAO: [Explique em 1 a 2 frases simples, acolhedoras e diretas. NUNCA invente nomes fictícios]
ALERTAS: [Liste de 1 a 3 motivos curtos observados, ou 'Nenhum' se seguro ou inconclusivo]
''';

    debugPrint('[GolpeAnalyzerService] Preparando imagem para envio (${tamanhoBytes ~/ 1024} KB)...');

    try {
      final base64Image = base64Encode(bytes);
      final mimeFinal = tipoMime ?? _getMimeType(nome);

      final response = await _postProxy({
        'tipo': 'imagem',
        'prompt': prompt,
        'imagem_base64': base64Image,
        'mime_type': mimeFinal,
      });

      debugPrint('[GolpeAnalyzerService] Resposta do proxy para imagem: ${response.statusCode}');

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body) as Map<String, dynamic>;
        if (json['sucesso'] == true) {
          return ResultadoDetalhado(
            status: _statusFromString(json['status']?.toString() ?? ''),
            explicacao: _sanitizarSaudacao(json['explicacao']?.toString() ?? '', currentUserName),
            alertasEncontrados: (json['alertas'] as List?)
                    ?.map((e) => e.toString())
                    .where((e) => e.trim().isNotEmpty)
                    .toList() ??
                <String>[],
          );
        } else {
          debugPrint('[GolpeAnalyzerService] Proxy retornou erro para imagem: ${json['erro']}');
          return ResultadoDetalhado(
            status: ResultadoAnalise.naoFoiPossivelAnalisar,
            explicacao: 'Não foi possível analisar a imagem no momento. Por favor, tente novamente.',
            alertasEncontrados: ['Indisponibilidade temporária do serviço de análise.'],
          );
        }
      } else {
        debugPrint('[GolpeAnalyzerService] Proxy retornou HTTP ${response.statusCode} para imagem: ${response.body}');
        return ResultadoDetalhado(
          status: ResultadoAnalise.naoFoiPossivelAnalisar,
          explicacao: 'Não foi possível analisar a imagem no momento (código ${response.statusCode}). Por favor, tente novamente.',
          alertasEncontrados: ['Indisponibilidade temporária do serviço de análise.'],
        );
      }
    } catch (e) {
      debugPrint('[GolpeAnalyzerService] Exceção ao analisar imagem: $e');
      return ResultadoDetalhado(
        status: ResultadoAnalise.naoFoiPossivelAnalisar,
        explicacao: 'Não foi possível analisar a imagem devido a uma falha de conexão. Verifique sua internet e tente novamente.',
        alertasEncontrados: ['Falha de conexão com a internet.'],
      );
    }
  }

  /// Remove saudações inventadas pela IA que não usem o nome real do usuário
  static String _sanitizarSaudacao(String explicacao, String currentUserName) {
    final firstName = currentUserName.isNotEmpty ? currentUserName.split(' ').first : '';
    final genericGreetingRegex = RegExp(
      r'^(ol[aá]|oi|aten[cç][aã]o|cuidado|prezad[oa]|querid[oa])[\s,]+(dona|seu|sr\.?|sra\.?|senhor[a]?)?[\s,]+[a-zà-ÿ]+[\s,:-]*',
      caseSensitive: false,
    );

    if (genericGreetingRegex.hasMatch(explicacao)) {
      final isOwnName = firstName.isNotEmpty &&
          explicacao.toLowerCase().startsWith('olá $firstName'.toLowerCase());
      if (!isOwnName) {
        final semSaudacao = explicacao.replaceFirst(genericGreetingRegex, '').trim();
        if (semSaudacao.isNotEmpty) {
          final primeiraLetra = semSaudacao[0].toUpperCase();
          final resto = semSaudacao.length > 1 ? semSaudacao.substring(1) : '';
          explicacao = '$primeiraLetra$resto';
          if (firstName.isNotEmpty) {
            explicacao = '$firstName, $explicacao';
          }
        }
      }
    }
    return explicacao;
  }

  static String _getMimeType(String path) {
    final ext = path.toLowerCase().split('.').last;
    switch (ext) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      default:
        return 'image/jpeg';
    }
  }
}
