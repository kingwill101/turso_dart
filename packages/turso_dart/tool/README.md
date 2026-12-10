# Turso browser setup

From `packages/turso_dart`, install the runtime into the Flutter example:

```sh
node tool/setup-browser.mjs example/web/turso
```

For your own application, pass its `web/turso` directory instead. Use a current
Node.js LTS and npm. The script installs `@tursodatabase/database-wasm@0.8.4`
in a temporary directory using `npm ci --ignore-scripts` and the checked-in
integrity lockfile. Ship the resulting `turso` directory with your web build.
The ~16 MB `main.es.js` bundle embeds its Wasm and worker code. No CDN, npm
installation, database credentials, or Rust toolchain is needed by the browser.
The import resolves relative to the HTML document's base URL, so deployments
under a path prefix must set the app's base URL accordingly.

Serve over HTTPS (or localhost) and configure the server to send these HTTP
**response headers** on the app and its worker resources:

```text
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
```

These allow the shared Wasm memory used by this build. The in-memory backend
does not use OPFS, does not perform cloud sync, and loses its contents on close
or reload. With COEP, serve your other app resources from the same origin or
ensure that the other origins allow them to be embedded.

## Run the browser contract tests

On Linux/macOS, from `packages/turso_dart`:

```sh
node tool/setup-browser.mjs test/turso
export TURSO_CHROME="$(command -v chromium)" # or the absolute path to Chrome
export CHROME_EXECUTABLE="$PWD/tool/test_browser.mjs"
dart test -p chrome test/async_web_test.dart
dart test -p chrome -c dart2wasm test/async_web_test.dart
```

`test_browser.mjs` is test-only: it adds the required response headers to the
test runner's loopback origin. It doesn't disable browser security, change your
system proxy, or run in a deployed app. The suite runs real SQL through the
same-origin Turso bundle under both Dart compilers.
