# Contributing

## Requirements

- Docker. Every Go command here runs inside a pinned `golang:1.27.2-bookworm`
  or `golangci/golangci-lint:v2.13.2` image (`scripts/go-docker.sh`,
  `scripts/golangci-lint-docker.sh`) rather than whatever Go your host
  package manager has — see the "why" in the comments at the top of each
  script. The Go image runs one patch ahead of `go.mod` until
  `golangci-lint` ships a release built with Go 1.27.2.
- [lefthook](https://github.com/evilmartians/lefthook) and
  [bun](https://bun.sh) (for commitlint). `bun install` then
  `lefthook install` once, after cloning.
- [Docker](https://www.docker.com/), for gitleaks: the hooks run it from the image
  pinned in `.github/gitleaks/Dockerfile` through `scripts/hook-tool.sh`, so nothing
  else is installed and the hook fails if Docker is missing. The
  pre-commit hook scans the staged changes and the pre-push hook scans the
  whole history. The `gitleaks` workflow does the same on every pull request
  and push to `main`, and is never path-filtered.

## Building and testing

```sh
./scripts/go-docker.sh go build ./...
./scripts/go-docker.sh go test -race ./...
./scripts/golangci-lint-docker.sh run ./...
./scripts/go-docker.sh sh -c "go run golang.org/x/vuln/cmd/govulncheck@v1.8.0 ./..."
```

`lefthook run pre-push` runs the same set (plus `go mod tidy -diff`) except
`govulncheck`, which CI owns, so that is the one command to run before opening a
pull request.

Two jobs share the dependency audit, both through
[advisory-scan](https://github.com/alrayyes/advisory-scan). The `govulncheck`
job runs on a pull request that changes a `.go` file, `go.mod` or `go.sum`, audits
the head and the base, and fails only on advisories the pull request adds. So
an advisory published overnight doesn't turn unrelated pull requests red.
`advisory-scan.yml` audits `main` daily, on every push that changes `go.mod`
or `go.sum`, and on demand, and keeps one open issue titled "Dependency
advisories". It closes that issue when the audit is clean. There's no ignore
list: an advisory with no fix stays in that issue until one ships.

No pre-push hook runs the audit: it would fail every push the day an
advisory lands on `main`, whatever the push changed. CI owns the gate. To
check by hand, run the `govulncheck` command from the build list above.

`scripts/build-reports.sh` turns `coverage.out` and `junit.xml` into the
published report layout; `scripts/build-reports.test.sh` checks it and runs
in the `test` job. The `pages-build` and `pages-deploy` jobs in `ci.yml` publish the result
on a push to `main`, after every required job is green. It needs GitHub
Pages set to the "GitHub Actions" source in the repo's settings.

## Regenerating the client

`internal/genclient/client.gen.go` is generated from `openapi/openapi.yaml`
by [oapi-codegen](https://github.com/oapi-codegen/oapi-codegen) — never hand-edit
it. The spec itself is pinned to a commit of
[alrayyes/pipeline-analytics](https://github.com/alrayyes/pipeline-analytics)
recorded in `openapi/SPEC_COMMIT`; `.github/workflows/regenerate.yml` bumps
that pin weekly and opens a pull request when pipeline-analytics' spec has
moved. To do it by hand:

```sh
./hack/fetch-spec.sh
./scripts/go-docker.sh sh -c \
  "go run github.com/oapi-codegen/oapi-codegen/v2/cmd/oapi-codegen@v2.8.0 \
   -generate types,client -package genclient \
   -o internal/genclient/client.gen.go openapi/openapi.yaml"
```

Diff `openapi/openapi.yaml` (not the generated Go) to decide whether a
change needs a major, minor or patch bump — see the "Versioning tracks the
contract, not the commits" note this repo's `CLAUDE.md` links to.
`.github/workflows/regenerate.yml` already does this automatically with
`oasdiff`, picking `feat`/`fix` and adding a `BREAKING CHANGE:` footer as
needed; a manual regeneration should classify the diff the same way before
writing the commit message by hand.

## Commits and releases

Commit messages follow [Conventional
Commits](https://www.conventionalcommits.org/), linted by commitlint on
`commit-msg`. Merging to `main` is what
[release-please](https://github.com/googleapis/release-please) reads to
keep an open release pull request with the next version and changelog;
merging that pull request tags the release. There's no separate build step
— a tagged commit is what `go get` resolves.

## Dependabot merges

Dependabot pull requests arm auto-merge themselves, under `RELEASE_TOKEN`. A
merge made with the default `GITHUB_TOKEN` starts no workflows, so `main` would
get no CI run and a `fix:` bump no release. A run that Dependabot triggers can't
read Actions secrets, so the repository holds `RELEASE_TOKEN` twice: under
Settings → Secrets and variables → Actions, and again under Dependabot. Rotate
both together.

`.github/scripts/auto-merge-token.test.sh` runs in the `changes` job. It fails
when a `*auto-merge.yml` workflow has no `gh pr merge` or `gh api …/merge` step
it recognises, or when such a step doesn't set `GH_TOKEN` to `RELEASE_TOKEN`. It
reads text, not YAML, so it guards against the usual slip and proves nothing
more.

## Branching

Every change lands through a pull request; nothing is pushed straight to
`main`.

## Contract tests

`contract/contract_test.go` runs against a Prism mock of the pinned spec
(`go test -tags=contract ./contract/...` with `PIPELINE_ANALYTICS_BASE_URL`
pointing at it, as the `contract` CI job does). It finds operations by
reflection over the generated client and calls each with generated
arguments, so a regeneration that adds query parameters or a whole
operation needs no edit there.

Two things it can't generate. A required enum query parameter needs its
type listed in `enumSamples`, or that operation fails with a 4xx naming it.
The other is a request body: each operation that takes one has a case in
`bodyCases` (`contract/body_test.go`) with a body valid against the spec's
schema, which must get the documented success status, and a body that breaks
the schema, which must get a 4xx from the mock. A new body operation without a
case fails `TestContract_EveryOperationIsAccountedFor`, naming it. Fix that by
adding the case.
