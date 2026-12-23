# Deployment

The documentation workflow builds the Jaspr site and uploads a Pages artifact.
The deploy job skips cleanly when the repository has not enabled GitHub Pages,
instead of failing with the Pages API 404 response.

One-time repository setup:

1. Open **Settings → Pages** in the GitHub repository.
2. Set **Source** to **GitHub Actions**.
3. Rerun **Publish documentation**, or push another change under `website/`.

The workflow uses Node 24-compatible first-party actions and the same Dart SDK as
the `docs` job in `ci.yml`. Keep the two in step: the locked website dependencies
need Dart 3.13.
