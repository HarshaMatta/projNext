# Next GitHub Pages site

This directory is a dependency-free static site intended for GitHub Pages.

## Publish

1. Push this repository to GitHub.
2. In the GitHub repository, open **Settings → Pages**.
3. Select **Deploy from a branch**, choose the publishing branch (normally `main`), then select the `/docs` folder.
4. Save. GitHub will display the public Pages URL once the deployment completes.
5. In App Store Connect, set the **Support URL** to `<Pages URL>/support/` and the **Privacy Policy URL** to `<Pages URL>/privacy/`.

Before App Store submission, add an easily accessible Privacy Policy link in the app’s Settings screen that points to the published `/privacy/` page.
