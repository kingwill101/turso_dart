# Turso Flutter example

The app opens `:memory:`, inserts `Alice` with a bound SQL parameter, queries
the row and closes the database. It uses the same Dart code on native and web.

For web, from this directory:

```sh
node ../tool/setup-browser.mjs web/turso
flutter run -d chrome --no-web-resources-cdn \
  --web-header=Cross-Origin-Opener-Policy=same-origin \
  --web-header=Cross-Origin-Embedder-Policy=require-corp
```

The screen should show **Read from Turso: Alice**. To deploy the example,
build with `flutter build web --release --no-web-resources-cdn`, serve
`build/web` over HTTPS, and send the same two response headers from your web
server. See [browser setup](../tool/README.md) for asset and test details.
