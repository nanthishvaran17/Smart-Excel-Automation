# Smart Excel Scan — Zero-Config Managed AI Proxy

Deploy this standalone Python 3 HTTP proxy (Cloud Run, Railway, Fly.io, or VPS) so mobile users can scan handwritten/multilingual tables with **0 API key setup** (10 free scans/day per user, configurable via `FREE_DAILY_LIMIT`).

## Run Locally / Deploy
```bash
export GEMINI_API_KEY="your-server-side-key"
export FREE_DAILY_LIMIT=10
python server.py
```

## Build APK pointing to your proxy
```bash
flutter build apk --release --dart-define=AI_PROXY_URL=https://your-proxy.example.com
```
