import 'package:flutter/foundation.dart';
import '../models/custom_prompt.dart';
import '../services/pocketbase_service.dart';

class CustomPromptProvider with ChangeNotifier {
  final PocketBaseService _pocketBaseService;

  List<CustomPrompt> _customPrompts = [];
  bool _isLoading = false;
  String? _error;

  CustomPromptProvider(this._pocketBaseService);

  List<CustomPrompt> get customPrompts => _customPrompts;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> loadCustomPrompts() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      _customPrompts = await _pocketBaseService.getCustomPrompts();
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<CustomPrompt> createCustomPrompt({
    required String name,
    required String promptText,
    required String fieldName,
    String responseFormat = 'json',
    bool enabled = true,
  }) async {
    try {
      final prompt = await _pocketBaseService.createCustomPrompt(
        name: name,
        promptText: promptText,
        fieldName: fieldName,
        responseFormat: responseFormat,
        enabled: enabled,
      );
      _customPrompts.add(prompt);
      notifyListeners();
      return prompt;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> updateCustomPrompt(String id, Map<String, dynamic> data) async {
    try {
      final updated = await _pocketBaseService.updateCustomPrompt(id, data);
      final index = _customPrompts.indexWhere((p) => p.id == id);
      if (index != -1) {
        _customPrompts[index] = updated;
        notifyListeners();
      }
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> deleteCustomPrompt(String id) async {
    try {
      await _pocketBaseService.deleteCustomPrompt(id);
      _customPrompts.removeWhere((p) => p.id == id);
      notifyListeners();
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  CustomPrompt? findPromptByFieldName(String fieldName) {
    try {
      return _customPrompts.firstWhere(
        (p) => p.fieldName == fieldName && p.enabled,
      );
    } catch (e) {
      return null;
    }
  }
}

