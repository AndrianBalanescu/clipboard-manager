import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SmartCommandBar Filter Logic', () {
    test('category keywords map to triage categories', () {
      expect(_mapCategory('show code'), 'CODE');
      expect(_mapCategory('snippet'), 'CODE');
      expect(_mapCategory('links'), 'URL');
      expect(_mapCategory('url'), 'URL');
      expect(_mapCategory('secrets'), 'CREDENTIAL');
      expect(_mapCategory('password'), 'CREDENTIAL');
      expect(_mapCategory('api key'), 'CREDENTIAL');
      expect(_mapCategory('json'), 'DATA');
      expect(_mapCategory('data'), 'DATA');
      expect(_mapCategory('text'), 'PROSE');
      expect(_mapCategory('note'), 'PROSE');
      expect(_mapCategory('transient'), 'TRANSIENT');
      expect(_mapCategory('otp'), 'TRANSIENT');
      // Word-boundary: "keyboard" should NOT trigger CREDENTIAL
      expect(_mapCategory('keyboard'), isNull);
      // Word-boundary: "keyword" should NOT trigger CREDENTIAL
      expect(_mapCategory('keyword'), isNull);
    });

    test('source app keywords map to source filters', () {
      expect(_mapSourceApp('terminal'), 'terminal');
      expect(_mapSourceApp('bash'), 'terminal');
      expect(_mapSourceApp('shell'), 'terminal');
      expect(_mapSourceApp('vs code'), 'code');
      expect(_mapSourceApp('cursor'), 'code');
      expect(_mapSourceApp('xcode'), 'code');
      expect(_mapSourceApp('chrome'), 'chrome');
      expect(_mapSourceApp('safari'), 'chrome');
      expect(_mapSourceApp('firefox'), 'chrome');
      expect(_mapSourceApp('iterm'), 'iterm');
      expect(_mapSourceApp('warp'), 'warp');
    });

    test('clear command resets all filters', () {
      expect(_isClearCommand('clear'), isTrue);
      expect(_isClearCommand('reset'), isTrue);
      expect(_isClearCommand('all items'), isTrue);
      expect(_isClearCommand('show code'), isFalse);
    });
  });
}

String? _mapCategory(String q) {
  final ql = q.toLowerCase().trim();
  if (RegExp(r'\bcode\b').hasMatch(ql) || RegExp(r'\bsnippet').hasMatch(ql)) return 'CODE';
  if (RegExp(r'\blink').hasMatch(ql) || RegExp(r'\burl').hasMatch(ql)) return 'URL';
  if (RegExp(r'\bsecret').hasMatch(ql) || RegExp(r'\bpassword').hasMatch(ql) || RegExp(r'\bcredential').hasMatch(ql) || RegExp(r'\bapi[- ]?key').hasMatch(ql)) return 'CREDENTIAL';
  if (RegExp(r'\bjson\b').hasMatch(ql) || RegExp(r'\bdata\b').hasMatch(ql) || RegExp(r'\byaml\b').hasMatch(ql)) return 'DATA';
  if (RegExp(r'\btext\b').hasMatch(ql) || RegExp(r'\bnote').hasMatch(ql) || RegExp(r'\bprose\b').hasMatch(ql) || RegExp(r'\bemail').hasMatch(ql)) return 'PROSE';
  if (RegExp(r'\btemp\b').hasMatch(ql) || RegExp(r'\botp\b').hasMatch(ql) || RegExp(r'\btransient\b').hasMatch(ql) || RegExp(r'\bone[- ]?time').hasMatch(ql)) return 'TRANSIENT';
  return null;
}

String? _mapSourceApp(String q) {
  final ql = q.toLowerCase().trim();
  if (RegExp(r'\bterminal\b').hasMatch(ql) || RegExp(r'\bshell\b').hasMatch(ql) || RegExp(r'\bbash\b').hasMatch(ql) || RegExp(r'\bzsh\b').hasMatch(ql) || RegExp(r'\bfish\b').hasMatch(ql)) return 'terminal';
  if (RegExp(r'\bvs\s?code\b').hasMatch(ql) || RegExp(r'\bvscode\b').hasMatch(ql) || RegExp(r'\beditor').hasMatch(ql) || RegExp(r'\bcursor\b').hasMatch(ql) || RegExp(r'\bxcode\b').hasMatch(ql) || RegExp(r'\bintellij\b').hasMatch(ql) || RegExp(r'\bidea\b').hasMatch(ql)) return 'code';
  if (RegExp(r'\bchrome\b').hasMatch(ql) || RegExp(r'\bsafari\b').hasMatch(ql) || RegExp(r'\bbrowser').hasMatch(ql) || RegExp(r'\bfirefox\b').hasMatch(ql) || RegExp(r'\bbrave\b').hasMatch(ql) || RegExp(r'\bedge\b').hasMatch(ql)) return 'chrome';
  if (RegExp(r'\biterm').hasMatch(ql)) return 'iterm';
  if (RegExp(r'\bwarp\b').hasMatch(ql) || RegExp(r'\balacritty\b').hasMatch(ql) || RegExp(r'\bhyper\b').hasMatch(ql)) return 'warp';
  return null;
}

bool _isClearCommand(String q) {
  return q.contains('clear') || q.contains('reset') || q.contains('all items');
}
