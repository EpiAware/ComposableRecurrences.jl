# [Release process](@id release-process)

Releases follow semantic versioning and are driven by the shared EpiAwarePackageTools workflows.

## Versions

- A patch version holds bug fixes and performance improvements.
- A minor version adds operators, modifiers, couplings or keywords, and keeps existing calls working.
- A major version changes an existing call or removes a public name.

`auto-version-increment.yaml` opens a pull request bumping the patch version after each merge to `main` that did not change the version.
A `/version major|minor|patch` comment on a pull request, from someone with write access, commits that increment to its branch instead.

## Registration

Comment `/register` on any issue or pull request, or run the Register workflow from the Actions tab.
`Register.yml` then asks JuliaRegistrator to register `main`'s head in the General registry.
Once the registry pull request merges, TagBot creates the GitHub release and its notes, and the docs deploy for the new version.

## Before registering

- All CI passes, including the AD and documentation builds.
- New public names have docstrings, tests and a place in the documentation.
- The docs environment does not pin EpiAwarePackageTools to its `main` branch.
