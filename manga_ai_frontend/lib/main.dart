import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

void main() {
  runApp(const MangaAiApp());
}

class MangaAiApp extends StatelessWidget {
  const MangaAiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'AI Manga Discovery Chatbot',
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0F0F14),
        cardColor: const Color(0xFF1B1B24),
        colorScheme: const ColorScheme.dark(
          primary: Colors.deepPurpleAccent,
          secondary: Colors.purpleAccent,
        ),
      ),
      home: const ChatPage(),
    );
  }
}

class ChatMessage {
  final String text;
  final bool isUser;
  final List<dynamic> results;

  ChatMessage({
    required this.text,
    required this.isUser,
    this.results = const [],
  });
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController promptController = TextEditingController();
  final List<ChatMessage> messages = [];
  final ScrollController scrollController = ScrollController();

  bool isLoading = false;
  final String apiUrl = 'http://127.0.0.1:8000/chat';

  Future<void> sendMessage() async {
    final prompt = promptController.text.trim();
    if (prompt.isEmpty) return;

    setState(() {
      messages.add(ChatMessage(text: prompt, isUser: true));
      isLoading = true;
    });

    promptController.clear();
    scrollToBottom();

    try {
      final response = await http.post(
        Uri.parse(apiUrl),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'prompt': prompt}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        final assistantMessage =
            data['assistant_message'] ?? 'Here are some recommendations.';
        final results = data['results'] ?? [];

        setState(() {
          messages.add(
            ChatMessage(
              text: assistantMessage,
              isUser: false,
              results: results,
            ),
          );
        });
      } else {
        setState(() {
          messages.add(
            ChatMessage(
              text: 'Server error: ${response.statusCode}\n${response.body}',
              isUser: false,
            ),
          );
        });
      }
    } catch (e) {
      setState(() {
        messages.add(
          ChatMessage(text: 'Failed to connect to backend.\n$e', isUser: false),
        );
      });
    } finally {
      setState(() {
        isLoading = false;
      });
      scrollToBottom();
    }
  }

  void scrollToBottom() {
    Future.delayed(const Duration(milliseconds: 150), () {
      if (scrollController.hasClients) {
        scrollController.animateTo(
          scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> openUrl(String? url) async {
    if (url == null || url.isEmpty) return;

    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.platformDefault);
    }
  }

  void showReadHerePlaceholder() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Read Here'),
        content: const Text(
          'Reading source integration is planned for the next phase.\n\nFor now, you can use View Details to open the title information page.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Widget buildBubble(ChatMessage message) {
    final alignment = message.isUser
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start;
    final bubbleColor = message.isUser
        ? Colors.deepPurpleAccent.withOpacity(0.85)
        : const Color(0xFF1E1E2A);

    return Column(
      crossAxisAlignment: alignment,
      children: [
        Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(14),
          constraints: const BoxConstraints(maxWidth: 700),
          decoration: BoxDecoration(
            color: bubbleColor,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            message.text,
            style: const TextStyle(fontSize: 15, height: 1.4),
          ),
        ),
        if (message.results.isNotEmpty)
          ...message.results.map((item) => buildRecommendationCard(item)),
      ],
    );
  }

  Widget buildGenreChips(List<dynamic> genres) {
    if (genres.isEmpty) {
      return const Text('Genres: N/A', style: TextStyle(color: Colors.white70));
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: genres.map((genre) {
        return Chip(
          label: Text(
            genre.toString(),
            style: const TextStyle(color: Colors.white),
          ),
          backgroundColor: Colors.deepPurple.withOpacity(0.25),
          side: BorderSide.none,
        );
      }).toList(),
    );
  }

  Widget buildRecommendationCard(dynamic item) {
    final imageUrl = item['image_url'];
    final title = item['title'] ?? 'No title';
    final type = item['type'] ?? 'Unknown';
    final score = item['score']?.toString() ?? 'N/A';
    final status = item['status'] ?? 'Unknown';
    final chapters = item['chapters']?.toString() ?? 'Unknown';
    final genres = item['genres'] ?? [];
    final why = item['why_it_matches'] ?? 'No explanation available.';
    final detailsUrl = item['jikan_url'];

    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 10),
      child: Card(
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (imageUrl != null && imageUrl.toString().isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(
                    imageUrl,
                    width: 95,
                    height: 135,
                    fit: BoxFit.cover,
                    webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
                    errorBuilder: (context, error, stackTrace) {
                      return Container(
                        width: 95,
                        height: 135,
                        color: Colors.grey.shade800,
                        alignment: Alignment.center,
                        child: const Icon(Icons.broken_image),
                      );
                    },
                  ),
                )
              else
                Container(
                  width: 95,
                  height: 135,
                  color: Colors.grey.shade800,
                  alignment: Alignment.center,
                  child: const Icon(Icons.image_not_supported),
                ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('Type: $type'),
                    const SizedBox(height: 4),
                    Text('Score: $score'),
                    const SizedBox(height: 4),
                    Text('Status: $status'),
                    const SizedBox(height: 4),
                    Text('Chapters: $chapters'),
                    const SizedBox(height: 10),
                    buildGenreChips(genres),
                    const SizedBox(height: 12),
                    Text(why, style: const TextStyle(height: 1.45)),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        ElevatedButton.icon(
                          onPressed: () => openUrl(detailsUrl),
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('View Details'),
                        ),
                        OutlinedButton.icon(
                          onPressed: showReadHerePlaceholder,
                          icon: const Icon(Icons.menu_book),
                          label: const Text('Read Here'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    promptController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Manga Discovery Chatbot'),
        centerTitle: true,
      ),
      body: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Ask naturally.\n\nExample:\n"a solo leveling like manhua or manga with darker plot"',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 18, color: Colors.white70),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: scrollController,
                    padding: const EdgeInsets.all(16),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      return buildBubble(messages[index]);
                    },
                  ),
          ),
          if (isLoading)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: CircularProgressIndicator(),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
            color: const Color(0xFF12121A),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: promptController,
                    minLines: 1,
                    maxLines: 4,
                    decoration: InputDecoration(
                      hintText: 'Type your manga request...',
                      filled: true,
                      fillColor: const Color(0xFF1E1E2A),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onSubmitted: (_) => sendMessage(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: isLoading ? null : sendMessage,
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
