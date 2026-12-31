# Glide Plugin SDK Developer Guide

Third-party plugins extend Glide with custom tools, connectors, and document processors while running in **isolated subprocesses** over typed JSON-RPC.

## Security Model

1. Newly installed plugins are **disabled by default**.
2. Every plugin must ship a `manifest.json` declaring `requiredPermissions`, `supportedActions`, `inputSchemas`, `outputSchemas`, `networkRequirements`, `storageRequirements`, and `supportedOperatingSystems`.
3. Users explicitly review and approve required permissions before a plugin can be enabled.
4. Plugins run with a stripped environment (`GLIDE_SANDBOX=1`) with no access to macOS Keychain secrets or user shell tokens, and are terminated automatically if they exceed their execution timeout.

## Example Plugin

See [plugins/examples/word-counter/manifest.json](../../plugins/examples/word-counter/manifest.json) and [plugins/examples/word-counter/plugin.py](../../plugins/examples/word-counter/plugin.py) for a complete working JSON-RPC plugin tested by `GlideTests`.
