import 'package:flutter_test/flutter_test.dart';
import 'package:clipboard_manager/utils/content_type_detector.dart';

void main() {
  group('ContentTypeDetector.detect', () {
    test('returns plain for empty string', () {
      expect(ContentTypeDetector.detect(''), ContentType.plain);
      expect(ContentTypeDetector.detect('   '), ContentType.plain);
    });

    test('detects URLs', () {
      expect(
        ContentTypeDetector.detect('https://example.com/path?q=1'),
        ContentType.url,
      );
      expect(
        ContentTypeDetector.detect('http://example.com'),
        ContentType.url,
      );
    });

    test('detects email addresses', () {
      expect(
        ContentTypeDetector.detect('user@example.com'),
        ContentType.email,
      );
      expect(
        ContentTypeDetector.detect('test.user+tag@domain.co.uk'),
        ContentType.email,
      );
    });

    test('detects JSON objects', () {
      expect(
        ContentTypeDetector.detect('{"key": "value", "num": 42}'),
        ContentType.json,
      );
    });

    test('detects JSON arrays', () {
      expect(
        ContentTypeDetector.detect('[1, 2, 3]'),
        ContentType.json,
      );
    });

    test('detects code blocks (markdown fences)', () {
      expect(
        ContentTypeDetector.detect('```\nfunction hello() {\n  return 1;\n}\n```'),
        ContentType.code,
      );
      expect(
        ContentTypeDetector.detect('~~~\nprint("hello")\n~~~'),
        ContentType.code,
      );
    });

    test('detects code without fences (pattern-based)', () {
      expect(
        ContentTypeDetector.detect('function add(a, b) {\n  return a + b;\n}'),
        ContentType.code,
      );
      expect(
        ContentTypeDetector.detect('def greet(name):\n    print(f"Hello {name}")'),
        ContentType.code,
      );
    });

    test('plain text is not misdetected as code', () {
      expect(
        ContentTypeDetector.detect('This is just a normal sentence.'),
        ContentType.plain,
      );
      expect(
        ContentTypeDetector.detect('Hello world, how are you today?'),
        ContentType.plain,
      );
    });

    test('url takes priority over code patterns', () {
      // A URL that contains "import" should still be detected as URL
      expect(
        ContentTypeDetector.detect('https://example.com/import/data'),
        ContentType.url,
      );
    });
  });

  group('ContentTypeDetector.detectLanguage', () {
    test('returns null for plain text', () {
      expect(
        ContentTypeDetector.detectLanguage('Hello world'),
        isNull,
      );
    });

    test('detects JavaScript', () {
      expect(
        ContentTypeDetector.detectLanguage('function foo() {\n  console.log("hi");\n}'),
        'javascript',
      );
      expect(
        ContentTypeDetector.detectLanguage('const x = 42;\nlet y = x => x + 1;'),
        'javascript',
      );
    });

    test('detects Python', () {
      expect(
        ContentTypeDetector.detectLanguage('def hello():\n    print("world")'),
        'python',
      );
      expect(
        ContentTypeDetector.detectLanguage('import os\nfrom sys import argv'),
        'python',
      );
    });

    test('detects Java', () {
      expect(
        ContentTypeDetector.detectLanguage(
          'public class Main {\n  public static void main(String[] args) {\n    System.out.println("hi");\n  }\n}',
        ),
        'java',
      );
    });

    test('detects C#', () {
      expect(
        ContentTypeDetector.detectLanguage('using System;\nnamespace App { }'),
        'csharp',
      );
    });

    test('detects C/C++', () {
      expect(
        ContentTypeDetector.detectLanguage('#include <iostream>\nint main() {\n  std::cout << "hi";\n}'),
        'cpp',
      );
    });

    test('detects Rust', () {
      expect(
        ContentTypeDetector.detectLanguage('fn main() {\n  let mut x = 1;\n  println!("{}", x);\n}'),
        'rust',
      );
    });

    test('detects Go', () {
      expect(
        ContentTypeDetector.detectLanguage('package main\nimport (\n  "fmt"\n)\nfunc main() {\n  fmt.Println("hi")\n}'),
        'go',
      );
    });

    test('detects PHP', () {
      expect(
        ContentTypeDetector.detectLanguage(r'<?php\n\$name = "world";\necho "Hello \$name";'),
        'php',
      );
    });

    test('detects SQL', () {
      expect(
        ContentTypeDetector.detectLanguage('SELECT * FROM users WHERE id = 1'),
        'sql',
      );
    });

    test('detects HTML', () {
      expect(
        ContentTypeDetector.detectLanguage('<!DOCTYPE html>\n<html>\n<div class="main">'),
        'html',
      );
    });

    test('detects CSS', () {
      expect(
        ContentTypeDetector.detectLanguage('.button {\n  color: red;\n}'),
        'css',
      );
    });

    test('detects Dart', () {
      expect(
        ContentTypeDetector.detectLanguage('class MyWidget extends StatelessWidget {\n  Widget build(BuildContext context) {\n    return MaterialApp();\n  }\n}'),
        'dart',
      );
    });

    test('extracts language from markdown code fence tag', () {
      expect(
        ContentTypeDetector.detectLanguage('```python\ndef foo():\n    pass\n```'),
        'python',
      );
      expect(
        ContentTypeDetector.detectLanguage('```javascript\nconst x = 1;\n```'),
        'javascript',
      );
    });
  });

  group('ContentTypeDetector._isCodeBlock logic (via detect)', () {
    test('multi-line code with real newlines is detected', () {
      // This test specifically validates that split('\n') works on real newlines
      const code = 'def foo():\n    return 42\n\ndef bar():\n    return 99\n';
      expect(ContentTypeDetector.detect(code), ContentType.code);
    });

    test('one-liner with code pattern is detected as code', () {
      // Single line with strong code indicator — should be code
      expect(
        ContentTypeDetector.detect('function hello() { return 42; }'),
        ContentType.code,
      );
    });

    test('mostly plain text with one code keyword is not misdetected', () {
      // The 30% threshold: 5 lines, only 1 has "class" — should NOT be code
      const text = 'This is a note about my class.\n'
          'I learned a lot today.\n'
          'The weather is nice.\n'
          'Going for a walk now.\n'
          'Will continue later.';
      expect(ContentTypeDetector.detect(text), ContentType.plain);
    });

    test('sufficient code density triggers code detection', () {
      // 4 lines: 2 with code patterns = 50% > 30% — should be code
      const text = 'function add(a, b) {\n'
          'return a + b;\n'
          'Here is a comment about it.\n'
          'class Calculator { }';
      expect(ContentTypeDetector.detect(text), ContentType.code);
    });
  });
}