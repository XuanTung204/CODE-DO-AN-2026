import 'package:flutter/material.dart';
import 'dart:convert';
import '../services/agv_service.dart';

class ChatWidget extends StatefulWidget {
  final String myUsername;
  const ChatWidget({super.key, required this.myUsername});

  @override
  State<ChatWidget> createState() => _ChatWidgetState();
}

class _ChatWidgetState extends State<ChatWidget> {
  final TextEditingController _msgController = TextEditingController();
  List<dynamic> chatHistory = [];
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _markAsSeen();
    AgvService.statusStream.listen((data) {
      if (data.containsKey('chatHistory') && mounted) {
        setState(() {
          chatHistory = data['chatHistory'];
        });
        _markAsSeen();
        _scrollToBottom();
      }
    });
  }

  void _markAsSeen() {
    AgvService.channel?.sink.add(jsonEncode({
      "chatSeen": true,
      "user": widget.myUsername
    }));
  }

  void _sendMessage() {
    String text = _msgController.text.trim();
    if (text.isNotEmpty && AgvService.channel != null) {
      AgvService.channel!.sink.add(jsonEncode({
        "chatMessage": text,
        "user": widget.myUsername
      }));
      _msgController.clear();
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: const BoxDecoration(
        color: Color(0xFF0F172A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(vertical: 15),
            decoration: const BoxDecoration(
              color: Colors.blueAccent,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: const Center(
              child: Text(
                "💬 LIÊN LẠC NỘI BỘ",
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(15),
              itemCount: chatHistory.length,
              itemBuilder: (context, index) {
                var msg = chatHistory[index];
                bool isMe = msg['user'] == widget.myUsername;
                List<dynamic> seenBy = msg['seenBy'] ?? [];
                
                return Align(
                  alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
                    child: Column(
                      crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                      children: [
                        Text(
                          isMe ? "Tôi" : msg['user'],
                          style: const TextStyle(color: Colors.white54, fontSize: 10),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          margin: const EdgeInsets.only(top: 2, bottom: 2),
                          decoration: BoxDecoration(
                            color: isMe ? Colors.blueAccent : Colors.white12,
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Text(
                            msg['text'],
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        if (isMe)
                          Text(
                            seenBy.isNotEmpty ? "✓ Đã xem" : "✓ Đã gửi",
                            style: TextStyle(
                              color: seenBy.isNotEmpty ? Colors.greenAccent : Colors.white54,
                              fontSize: 10,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _msgController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: "Nhập tin nhắn...",
                      hintStyle: const TextStyle(color: Colors.white54),
                      filled: true,
                      fillColor: Colors.white12,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                    ),
                    onSubmitted: (_) => _sendMessage(),
                  ),
                ),
                const SizedBox(width: 8),
                CircleAvatar(
                  backgroundColor: Colors.blueAccent,
                  child: IconButton(
                    icon: const Icon(Icons.send, color: Colors.white),
                    onPressed: _sendMessage,
                  ),
                )
              ],
            ),
          ),
        ],
      ),
    );
  }
}
