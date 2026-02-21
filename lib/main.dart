import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

final _secureStorage = const FlutterSecureStorage();

Future<void> _storeCredentials() async {
  await _secureStorage.write(
    key: 'username',
    value: dotenv.env['API_USERNAME'],
  );
  await _secureStorage.write(
    key: 'password',
    value: dotenv.env['API_PASSWORD'],
  );
}

Future<String> getDeviceUserId() async {
  final prefs = await SharedPreferences.getInstance();

  String? userId = prefs.getString('user_id');

  if (userId == null) {
    userId = const Uuid().v4();
    await prefs.setString('user_id', userId);
  }

  return userId;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: ".env");
  runApp(const ChatApp());
}

class ChatMessage {
  String text;
  final bool isUser;
  final bool isStreaming;

  ChatMessage({
    required this.text,
    required this.isUser,
    this.isStreaming = false,
  });
}

class ChatApp extends StatelessWidget {
  const ChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: ChatScreen(),
    );
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController controller = TextEditingController();
  final List<Map<String, dynamic>> messages = [];
  final ScrollController _scrollController = ScrollController();
  bool _historyLoaded = false;

  late WebSocketChannel channel;
  late String username = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _storeCredentials(); // make sure credentials are stored first
      await _loadChatHistory();
    });
    getDeviceUserId().then((id) {
      setState(() {
        username = "User-$id";
      });
    });
    channel = WebSocketChannel.connect(
      Uri.parse("wss://loved-solid-shiner.ngrok-free.app/ws"),
    );

    // 🔵 Listen for messages from server
    channel.stream.listen((event) {
      final data = jsonDecode(event);
      setState(() {
        messages.add(data);
      });
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;

      // First jump to allow layout to settle
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);

      // Then animate to the true bottom on the next frame
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scrollController.hasClients) return;

        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      });
    });
  }

  Future<void> _loadChatHistory() async {
    if (username.isEmpty) {
      _historyLoaded = false;
      return;
    }

    if (_historyLoaded) return;
    _historyLoaded = true;

    try {
      final apiUsername = await _secureStorage.read(key: 'username') ?? '';
      final password = await _secureStorage.read(key: 'password') ?? '';
      if (apiUsername.isEmpty || password.isEmpty) return;

      final basicAuth =
          'Basic ${base64Encode(utf8.encode('$apiUsername:$password'))}';

      final response = await http.get(
        Uri.parse('https://loved-solid-shiner.ngrok-free.app/ws/history'),
        headers: {
          'Authorization': basicAuth,
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode != 200) return;
      final List data = jsonDecode(response.body);
      final List<ChatMessage> historyMessages = [];
      for (final item in data) {
        final String user = (item['user'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final String text = (item['text'] ?? '').toString();
        final bool isUser =
            username.isNotEmpty && user == username.toLowerCase();
        debugPrint("user='$user', isUser=$isUser, text=$text");
        historyMessages.add(ChatMessage(text: text, isUser: isUser));
      }
      if (historyMessages.isEmpty) return;
      setState(() {
        // 🔥 DO NOT CLEAR — ONLY PREPEND HISTORY ONCE
        messages.insertAll(
          0,
          historyMessages.map(
            (m) => {"user": m.isUser ? username : "Remote", "text": m.text},
          ),
        );

        debugPrint("✅ Injected ${historyMessages.length} history messages");
      });

      _scrollToBottom();
    } catch (e) {
      _historyLoaded = false;
      debugPrint("❌ Failed to load history: $e");
    }
  }

  void sendMessage() {
    if (controller.text.isEmpty) return;
    final msg = {"user": username, "text": controller.text};
    channel.sink.add(jsonEncode(msg));
    controller.clear();
  }

  @override
  void dispose() {
    channel.sink.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("WebSocket Chat"),
        backgroundColor: Colors.deepPurple,
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(8),
              itemCount: messages.length,
              itemBuilder: (context, index) {
                final isMe =
                    username.isNotEmpty && messages[index]["user"] == username;
                return Align(
                  alignment: isMe
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isMe ? Colors.deepPurple : Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: isMe
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.start,
                      children: [
                        Text(
                          messages[index]["user"],
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: isMe ? Colors.white : Colors.black,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          messages[index]["text"],
                          style: TextStyle(
                            color: isMe ? Colors.white : Colors.black,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    hintText: "Message...",
                    contentPadding: EdgeInsets.all(12),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.send, color: Colors.deepPurple),
                onPressed: sendMessage,
              ),
            ],
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}
