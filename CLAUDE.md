# ScholarLens

The Mac app is in `native/`: `ScholarCore` has the models and services, `ScholarUI` the views. The older web app is in `src/`.

- Build and test on this Mac, not with GitHub Actions: `cd native && swift test`, then `scripts/bundle.sh` for a signed app.
- Set `SCHOLARLENS_HOME` to a temporary folder whenever you launch the app, so that the real library is never touched.
- Before changing a screen, read the design rules:

@native/DESIGN.md
