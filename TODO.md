# ClipboardApp — Status & Roadmap

## 🎯 Ce s-a implementat și verificat (Status Curent)

1. **Transformări In-Process (<2ms, Pure Dart)**
   - JSON $\to$ TypeScript, Dart (`fromJson`/`toJson`), SQL Schema.
   - cURL $\to$ JS Fetch, Python Requests.
   - JWT Decoder & Unix Timestamp Parser.
   - Secret Redaction Shield (mascare automată pentru chei OpenAI, GitHub, AWS, Bearer, RSA keys).

2. **Triage Local & Context Inteligent**
   - Tier 0 Deterministic Triage (`CODE`, `URL`, `DATA`, `CREDENTIAL`, `TRANSIENT`, `PROSE`) cu suport pentru `source_app` (macOS).
   - Inferență a contextului de proiect (nume proiect din path-uri și comenzi `git clone/checkout` în text).
   - Tool de Triage Retroactiv pentru istoricul existent.
   - Smart Command Bar: dialog natural-language pentru filtrare pe triage category, source app, content type.

3. **Curățare & Istoric (History Clean & Cluster Wizard)**
   - Gruparea editărilor iterative rapide (salvează doar versiunea finală).
   - Curățarea automată a OTP-urilor și codurilor temporare.
   - Dialog de revizuire sigură înainte de ștergere.

4. **Arhitectură & Backend PocketBase**
   - Daemon PocketBase integrat pe portul unic `8099`.
   - Documentație interactivă OpenAPI 3.1 & Scalar Reference la `http://127.0.0.1:8099/docs`.
   - Diagnostice live în setări pentru conexiune AI, Embedding și Reranker.
   - Suită de teste extinsă (unit + widget). Verificare: `flutter test`.

---

## ⏳ Ce a mai rămas de făcut (Backlog & Roadmap)

1. **Scaffolding Linux & Windows**:
   - Rularea `flutter create --platforms=linux,windows .` pentru a genera folderele native și a atașa binarele PocketBase corespunzătoare.
2. **Fallback Cloud Opțional (Tier 1 Jev / LLM)**:
   - Câmp opțional în Settings pentru cheie API TypeSafe Jev (pentru cazurile cu încredere sub 85%).
3. **Sincronizare Multi-Device**:
   - Conectarea opțională a instanței locale PocketBase la un nod remote sau p2p.
