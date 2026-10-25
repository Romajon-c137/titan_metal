part of 'chat_screen.dart';

extension _ComposerActions on _ChatScreenState {
  Future<void> _structured(
      int conversationId, Map<String, dynamic> data) async {
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend || _sending) return;
    _setSending(true);
    try {
      await backend.sendStructuredMessage(conversationId, data);
      _refreshAfterSend();
      _scrollBottom();
    } catch (e) {
      _notice('Сообщение не отправлено: $e');
    } finally {
      _setSending(false);
    }
  }

  Future<void> _shareContact() async {
    try {
      final contacts = await ref.read(backendProvider).contacts();
      if (!mounted) return;
      final contact = await showModalBottomSheet<Contact>(
          context: context,
          showDragHandle: true,
          builder: (c) => SafeArea(
                  child: ListView(children: [
                const ListTile(title: Text('Отправить контакт')),
                for (final item
                    in contacts.where((c) => c.primaryPhone != null))
                  ListTile(
                      leading: const Icon(Icons.person_outline),
                      title: Text(item.displayName),
                      subtitle: Text(item.primaryPhone!),
                      onTap: () => Navigator.pop(c, item))
              ])));
      if (contact != null)
        await _structured(widget.conversationId, {'contact_id': contact.id});
    } catch (e) {
      _notice('Контакты недоступны: $e');
    }
  }

  Future<void> _createPoll() async {
    final question = TextEditingController(), options = TextEditingController();
    final result = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('Новый опрос'),
                content: SingleChildScrollView(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                  TextField(
                      controller: question,
                      maxLength: 255,
                      decoration: const InputDecoration(labelText: 'Вопрос')),
                  TextField(
                      controller: options,
                      minLines: 3,
                      maxLines: 8,
                      decoration: const InputDecoration(
                          labelText: 'Варианты, каждый с новой строки',
                          hintText: 'Да\nНет'))
                ])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('Отмена')),
                  FilledButton(
                      onPressed: () {
                        final list = options.text
                            .split('\n')
                            .map((v) => v.trim())
                            .where((v) => v.isNotEmpty)
                            .toList();
                        if (question.text.trim().isEmpty ||
                            list.length < 2 ||
                            list.length > 12 ||
                            list.toSet().length != list.length ||
                            list.any((v) => v.length > 100)) {
                          _notice(
                              'Нужен вопрос и 2–12 разных вариантов до 100 символов');
                          return;
                        }
                        Navigator.pop(c, {
                          'poll_question': question.text.trim(),
                          'poll_options': list
                        });
                      },
                      child: const Text('Отправить'))
                ]));
    question.dispose();
    options.dispose();
    if (result != null) await _structured(widget.conversationId, result);
  }

  Future<void> _forward(ChatMessage message) async {
    try {
      final chats = await ref.read(backendProvider).conversations();
      if (!mounted) return;
      final target = await showModalBottomSheet<Conversation>(
          context: context,
          showDragHandle: true,
          builder: (c) => SafeArea(
                  child: ListView(children: [
                const ListTile(title: Text('Переслать сообщение')),
                for (final chat in chats)
                  ListTile(
                      leading: const Icon(Icons.chat_bubble_outline),
                      title: Text(chat.title),
                      onTap: () => Navigator.pop(c, chat))
              ])));
      if (target != null)
        await _structured(target.id, {'forward_message_id': message.id});
    } catch (e) {
      _notice('Пересылка не выполнена: $e');
    }
  }
}
