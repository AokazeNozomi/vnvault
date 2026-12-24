# Documentation build

Use the workspace Flutter SDK and Node.js 24. From the repository root, run

```sh
flutter pub get
cd packages/vnvault_client
dart doc --output ../../docs/site/public/dart
cd ../../docs/site
npm ci --ignore-scripts
npm run build
```

Serve `docs/site/dist/` at the root of a dedicated static origin. Set `DOCS_SITE` to its public URL before building to generate a sitemap. When unset, Astro skips the sitemap with a warning. The site bundles Starlight, Scalar, the OpenAPI specification and Dart client documentation separately from the application. The documentation workflow publishes a build artifact. It does not deploy anything.

Edit the source guides in `docs/`, the extension schema in `docs/extensions/` and the HTTP contract in `docs/site/public/openapi.yaml`. Regenerate the Serverpod client before documenting changed endpoints. The build derives the RPC signatures and guide pages, checks the repository index and HTTP contract, then tests local links and anchors in the generated guides. An unsupported generated method format fails the build. Re-run the build when the source guides or generated client change.
