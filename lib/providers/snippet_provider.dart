import 'package:flutter/foundation.dart';
import '../models/snippet.dart';
import '../services/pocketbase_service.dart';

class SnippetProvider with ChangeNotifier {
  final PocketBaseService _pocketBaseService;

  List<Snippet> _snippets = [];
  bool _isLoading = false;
  String? _error;
  String? _filterCategory;

  List<Snippet> get snippets => _filterCategory == null
      ? _snippets
      : _snippets.where((s) => s.category == _filterCategory).toList();

  List<String> get categories =>
      _snippets.map((s) => s.category).toSet().toList()..sort();

  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get filterCategory => _filterCategory;

  SnippetProvider(this._pocketBaseService);

  Future<void> loadSnippets() async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _snippets = await _pocketBaseService.getSnippets();
    } catch (e) {
      _error = e.toString();
    }
    _isLoading = false;
    notifyListeners();
  }

  void setCategoryFilter(String? category) {
    _filterCategory = category;
    notifyListeners();
  }

  Future<void> addSnippet({
    required String title,
    required String content,
    String category = 'General',
    String? shortcut,
  }) async {
    try {
      final snippet = await _pocketBaseService.createSnippet(
        title: title,
        content: content,
        category: category,
        shortcut: shortcut,
      );
      _snippets.add(snippet);
      _snippets.sort((a, b) => a.title.compareTo(b.title));
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  Future<void> updateSnippet(Snippet snippet) async {
    try {
      final updated = await _pocketBaseService.updateSnippet(snippet.id, {
        'title': snippet.title,
        'content': snippet.content,
        'category': snippet.category,
        'shortcut': snippet.shortcut ?? '',
      });
      final idx = _snippets.indexWhere((s) => s.id == updated.id);
      if (idx != -1) _snippets[idx] = updated;
      _snippets.sort((a, b) => a.title.compareTo(b.title));
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }

  Future<void> deleteSnippet(String id) async {
    try {
      await _pocketBaseService.deleteSnippet(id);
      _snippets.removeWhere((s) => s.id == id);
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
    }
  }
}