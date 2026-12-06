# Contributing to OpenUsage

**OpenUsage is issue-first. An external pull request is closed automatically, without review, unless it links an open issue that a maintainer has labeled `approved` and assigned to the PR's author.**

By design, most external pull requests are closed. It's not personal — it keeps a small, focused project sane. Read this entire document before opening a PR.

## Pull Request Policy

1. Open or comment on an issue describing the change, and tell maintainers you'd like to work on it
2. Wait for a maintainer to add the `approved` label and assign the issue to you
3. Fork the repo
4. Create a branch (`feat/my-change`, `fix/some-bug`, etc.)
5. Make only the approved change
6. Build and test it as [AGENTS.md](AGENTS.md#running--testing-changes) describes
7. Open a PR against `main` and link the issue with `Fixes #<issue>`

A closure is reversible: once the issue is approved and assigned to you, reopen the PR or open a focused replacement. Maintainers, collaborators, and Dependabot may open PRs directly, and maintainers can override the automation with the `keep-open` label.

A PR that adds more than 1,000 lines receives an automatic warning encouraging a smaller, more focused change. Deletions don't count toward that threshold, and the PR stays open.

## Philosophy

OpenUsage is highly opinionated. It focuses on clean design, fast performance, and a great user experience. The feature set is intentionally limited to core functionality: tracking AI coding subscription usage, nothing more. Contributions that try to expand that scope, add unnecessary complexity, or compromise the UX will be closed.

## Ground Rules

- No feature creep. If it's not about usage tracking, it doesn't belong here.
- No AI-generated commit messages. Write your own.
- Test your changes. If it touches UI, include before/after screenshots; maintainers check them during review.
- Keep it simple. Don't over-engineer.
- One PR per concern. Don't bundle unrelated changes.
- Match the existing design language. OpenUsage has a specific look and feel — [AGENTS.md](AGENTS.md) documents the display conventions.

## License Agreement

By submitting a pull request, you agree that your contribution is licensed under the [MIT License](LICENSE) that covers this project.

## How to Contribute

### Add a provider

Follow [docs/adding-a-provider.md](docs/adding-a-provider.md).

You can also [open an issue](https://github.com/robinebers/openusage/issues/new?template=new_provider.yml) to request a provider without building it yourself.

### Fix a bug

1. Describe the root cause and fix
2. Include before/after screenshots for UI bugs
3. Add a regression test if applicable

### Request a feature

[Open an issue](https://github.com/robinebers/openusage/issues/new?template=feature_request.yml) and make your case.

## What Gets Accepted

- Bug fixes with clear descriptions
- New providers that follow the existing provider architecture
- Documentation improvements
- Performance improvements with benchmarks
- Accessibility improvements

## What Gets Rejected

- PRs that bundle unrelated changes
- Features that expand the scope beyond usage tracking
- Changes that compromise speed, simplicity, or the existing UX
- PRs without testing evidence
- Code with no clear purpose or explanation
- Cosmetic-only changes without prior discussion

## Code Standards

[AGENTS.md](AGENTS.md) is the engineering contract.

## Maintainers

- [@robinebers](https://github.com/robinebers) (lead)
- [@validatedev](https://github.com/validatedev)
- [@davidarny](https://github.com/davidarny)

All PRs require approval from at least 2 maintainers before merging.
Release tags (`v*`) are owner-managed and can only be created by [@robinebers](https://github.com/robinebers).

## Questions?

Open a [bug report](https://github.com/robinebers/openusage/issues/new?template=bug_report.yml) or [feature request](https://github.com/robinebers/openusage/issues/new?template=feature_request.yml) using the issue templates.
