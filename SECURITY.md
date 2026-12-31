# Security Policy — Project Glide

## Security Architecture

Glide is designed around **least privilege**, **strict separation of AI planning and OS execution**, **local-first privacy**, and **unbypassable human control**.

### Core Guarantees

1. **No Raw Shell Access for AI Models:** AI models only emit typed `GlideAction` requests validated against explicit schemas and evaluated by `SecurityPolicyEngine`.
2. **Untrusted Content Isolation:** Content from websites, emails, PDFs, OCR, and screen capture is tagged `ContentTrust.untrustedExternal` and cannot silently trigger medium- or high-risk actions or alter policy settings.
3. **Action Risk Classification:**
   - **Low Risk:** App launch, permitted navigation, authorized document reads, local calculations, drafts.
   - **Medium Risk:** File rename/move, modifying existing authorized documents, non-sensitive preferences.
   - **High Risk:** File deletion, sending external messages, form submission, software installation, purchases/financial transactions, permission changes, sharing confidential data.
4. **Hardware-Independent Emergency Stop:** Default shortcut `Command + Control + Option + .` (configurable) plus a persistent visible Stop button immediately halts dispatch, cancels async tasks, and releases input control independent of any AI model.
5. **Credential Isolation:** API keys and tokens are stored exclusively in macOS Keychain (`Security.framework`). `SensitiveDataRedactor` strips secrets, tokens, private keys, credit card numbers, and OTPs before persistence or logging.
6. **Local-Only Enforcement:** In `Local Only` routing mode or `PRIVATE` operating mode, outbound cloud inference requests are rejected at the network/router boundary with zero silent fallback.
7. **Plugin Isolation:** Third-party plugins declare explicit capabilities, network, and storage requirements in their manifest, default to disabled until user permission review, and execute in isolated subprocesses via typed JSON-RPC.

## Reporting a Vulnerability

Please report security issues privately to the repository maintainers via GitHub Security Advisories rather than opening a public issue.
