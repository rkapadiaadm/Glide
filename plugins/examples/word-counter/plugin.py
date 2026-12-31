#!/usr/bin/env python3
import json
import sys

def main():
    raw = sys.stdin.read().strip()
    if not raw:
        print(json.dumps({"ok": False, "output": {}, "error": "Empty request"}))
        return
    req = json.loads(raw)
    action = req.get("action")
    params = req.get("parameters", {})
    if action == "text.word_count":
        text = params.get("text", "")
        words = len(text.split())
        chars = len(text)
        print(json.dumps({
            "ok": True,
            "output": {"words": str(words), "characters": str(chars)},
            "error": None
        }))
    else:
        print(json.dumps({"ok": False, "output": {}, "error": f"Unknown action: {action}"}))

if __name__ == "__main__":
    main()
