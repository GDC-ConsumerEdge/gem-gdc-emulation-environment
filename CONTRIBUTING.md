# Contributing

Want to contribute? Great! First, read this page.

## Contributor License Agreement

Contributions to this project must be accompanied by a Contributor License
Agreement. You (or your employer) retain the copyright to your contribution;
this simply gives us permission to use and redistribute your contributions as
part of the project. Head over to <https://cla.developers.google.com/> to see
your current agreements on file or to sign a new one.

You generally only need to submit a CLA once, so if you've already submitted one
(even if it was for a different project), you probably don't need to do it
again.

## AI tool Use

We expect our contributors to embrace AI tools.

This policy ensures that AI-generated contributions are always guided,
validated, and owned by a skilled human, promoting better software and a
stronger community than policing how code gets written.

### Policy

While contributors can use any AI tools to create their contributions, **human
oversight is mandatory**. All AI-generated content must be thoroughly reviewed
by the contributor before being submitted for review. The contributor remains
the sole author and is fully responsible for the contribution's accuracy,
quality, and maintainability. **AI should augment your abilities, not replace
your critical judgment.** Contributors should ensure their work meets a high
standard before seeking review, respecting maintainers' time, and must be
**prepared to discuss and justify their contributions** during the review
process.

All submissions to Google Open Source projects need to follow Google’s
Contributor License Agreement (CLA), which covers any original work of
authorship included in the submission. This doesn’t prohibit the use of coding
assistance tools, including tool-, AI-, or machine-generated code, as long as
these submissions abide by the CLA's requirements.

## Local Development Environment Setup

GEM is a multi-language, infrastructure-as-code project built from Terraform,
Ansible, Go, Python, and Bash. The feature you work on determines which
toolchain you need, but the linters and the pre-commit test hooks run across all
of them. It is recommended to install everything once rather than piecemeal.

The tooling used for local development does not need a GCP project, credentials,
or network access to Google Cloud. The linters and the unit tests run against
mocked providers and local playbook renders, and they create no infrastructure.

You only need the development tools for GEM in
[Development tooling for GEM environments](#development-tooling-for-gem-environments)
when you provision an actual GEM environment.

Linux and macOS are both supported as development machines.

### Required tooling

Minimum versions are declared in each component's configuration file rather than
duplicated here:

| Tool         | Version source                                                                                     | Used for                                                                                                                               |
| :----------- | :------------------------------------------------------------------------------------------------- | :------------------------------------------------------------------------------------------------------------------------------------- |
| `python3`    | `requires-python` in [`api/pyproject.toml`](api/pyproject.toml)                                    | `pre-commit`, Ansible, and the `api/` service                                                                                          |
| `pre-commit` | Current release                                                                                    | All pre-commit checks in [`.pre-commit-config.yaml`](.pre-commit-config.yaml)                                                          |
| `terraform`  | `required_version` in [`terraform/cluster/main.tf`](terraform/cluster/main.tf)                     | `terraform/` modules, the `terraform_fmt`, `terraform_tflint`, and `terraform_validate` pre-commit hooks, and the Terraform unit tests |
| `tflint`     | Current release                                                                                    | The `terraform_tflint` hook                                                                                                            |
| `ansible`    | Current release of the `ansible` package, not `ansible-core`                                       | `ansible/` playbooks and roles, the `ansible-lint` pre-commit hook, and the Ansible unit tests                                         |
| `go`         | `go` directive in [`operators/gem-network-operator/go.mod`](operators/gem-network-operator/go.mod) | `operators/gem-network-operator`, and the Go-based pre-commit hooks                                                                    |
| `uv`         | Current release                                                                                    | GEM REST API, `ruff`, and `pytest`                                                                                                     |
| `shellcheck` | Any recent release                                                                                 | The `shellcheck` pre-commit hook                                                                                                       |
| `jq`         | Any recent release                                                                                 | `ansible/inventory.sh`, the dynamic inventory                                                                                          |

> [!IMPORTANT]
> You need Go installed on your development machine even if you never touch Go
> code. `pre-commit` builds `yamlfmt`, `gitleaks`, `addlicense`, and
> `golangci-lint` from source using the `go` binary on your `PATH`, and it will
> not install Go for you. Many of these run on every commit, including
> documentation-only commits.

### Install the tooling

#### On Debian or Ubuntu

Install the system packages with `apt-get`:

```bash
sudo apt-get update
sudo apt-get install -y ansible ansible-lint python3 python3-pip python3-venv golang-go shellcheck jq
```

Install `uv` using the
[official installer](https://docs.astral.sh/uv/getting-started/installation/):

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
```

#### On macOS with Homebrew

Install the core packages with Homebrew:

```bash
brew install python@3.13 go shellcheck jq uv
```

Install `terraform` and `tflint` from their upstream releases:

- [Terraform](https://developer.hashicorp.com/terraform/install)
- [TFLint](https://github.com/terraform-linters/tflint#installation)

Install the Python tools in a way that keeps them isolated in a virtual
environment. `uv tool` and `pipx` both work, `uv` is preferred and used
throughout this documentation:

```bash
for tool in pre-commit ansible; do
  uv tool install ${tool}
done

uv tool install mdformat \
--with mdformat-gfm \
--with mdformat-frontmatter \
--with mdformat-gfm-alerts
```

Confirm that your distribution's Go build satisfies the minimum Golang version
in
[`operators/gem-network-operator/go.mod`](operators/gem-network-operator/go.mod).
An older version will fail to build the operator:

```bash
go version

# macOS
go version go1.27.1 darwin/arm64

# Linux
go version go1.26.2 linux/amd64
```

Distribution packages often lag. If your Go version is older, install a current
release from [go.dev/dl](https://go.dev/dl/) and put it ahead of the system Go
on your `PATH`.

### Install the Git hooks

Clone the repository, then install the hooks from the repository root:

```bash
cd ${REPO_ROOT}
pre-commit install --install-hooks
pre-commit install --hook-type commit-msg --hook-type pre-push
```

Both commands are necessary as `.pre-commit-config.yaml` registers hooks at
three Git stages:

| Stage        | Hooks                                                                                                                                                                      |
| :----------- | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `pre-commit` | Whitespace, YAML lint and format, Markdown format, secret scanning, Terraform format/lint/validate, `ansible-lint`, `ruff`, `golangci-lint`, license headers, `shellcheck` |
| `commit-msg` | `conventional-pre-commit`, which enforces [Conventional Commits](https://www.conventionalcommits.org/) so `release-please` can build the changelog                         |
| `pre-push`   | The unit-test suites in `scripts/run-unit-tests.sh`                                                                                                                        |

### Using Jujutsu (`jj fix`)

If you use [Jujutsu](https://jj-vcs.github.io/jj/) (`jj`), the repository
includes [`.jjconfig.toml`](.jjconfig.toml) and
[`scripts/jj-fix-pre-commit.sh`](scripts/jj-fix-pre-commit.sh) so `jj fix` runs
the formatting and auto-fixing hooks declared in
[`.pre-commit-config.yaml`](.pre-commit-config.yaml) (`trailing-whitespace`,
`end-of-file-fixer`, `yamlfmt`, `mdformat`, `terraform_fmt`, `ruff`,
`ruff-format`, and `addlicense`).

Jujutsu does not auto-load tracked repository config files for security reasons.
Run `jj fix` with `--config-file`, or append `.jjconfig.toml` once to your local
repository config:

```bash
# Run jj fix using the checked-in config without changing local jj settings
jj --config-file .jjconfig.toml fix

# Enable jj fix permanently for this clone
cat .jjconfig.toml >> "$(jj config path --repo)"
jj fix
```

Check-only linters (`tflint`, `terraform_validate`, `ansible-lint`,
`golangci-lint`, `shellcheck`, and `gitleaks`) do not rewrite files, so run
`pre-commit run --all-files` before opening a pull request.

### Initialize the Terraform modules

The `terraform_validate` and `terraform_tflint` hooks need each module's
providers downloaded. Initialize all four without touching remote state:

```bash
# Download Terraform providers for every module without initializing GCS state
cd ${REPO_ROOT}
for dir in terraform/foundation terraform/admin-workstation terraform/cluster \
           terraform/cloudbuild; do
  terraform -chdir="${dir}" init -backend=false
done
```

`-backend=false` skips the GCS backend declared in each module's `backend.tf`,
so this works on a fresh clone with no bucket and no credentials.

### Verify your setup

Run the full lint pass and the full unit-test suite:

```bash
cd ${REPO_ROOT}
pre-commit run --all-files
./scripts/run-unit-tests.sh
```

`scripts/run-unit-tests.sh` checks for the tools each suite needs before it runs
and exits with detail on the missing tool if one is absent. This makes it a
usable installation check on its own. It runs four test suites:

| Flag          | Suite                                                                                                                                                    |
| :------------ | :------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `--terraform` | `terraform test` against temporary copies of the five `terraform/` modules, using `mock_provider "google"`                                               |
| `--ansible`   | Four check-mode playbooks in `ansible/tests/`: template rendering, parameter validation, VXLAN interface rendering, and component template/script checks |
| `--go`        | `go test -v -cover ./...` in `operators/gem-network-operator`                                                                                            |
| `--python`    | `uv run --frozen pytest -v --cov=gem_api` in `api/`                                                                                                      |
| `--all`       | All four suites, which is also the default when you pass no flags                                                                                        |

While iterating on one area, run just that suite:

```bash
./scripts/run-unit-tests.sh --go
```

You can also run either the Python or Go test suites directly:

```bash
# Python
cd api && uv sync && uv run pytest -v

# Go
cd operators/gem-network-operator && go test ./...
```

To skip a slow or irrelevant hook for a single run, use the `SKIP` env variable.

```bash
SKIP=terraform_validate,golangci-lint pre-commit run --all-files
```

### Development tooling for GEM environments

You need these tools to provision or interact with a real GEM environment. These
tools are not needed to run linters or unit tests:

- [Google Cloud SDK](https://cloud.google.com/sdk) (`gcloud`), authenticated,
  with
  [Application Default Credentials](https://docs.cloud.google.com/docs/authentication/application-default-credentials)
  configured. `ansible/inventory.sh` reads Terraform state from GCS through it
  and tunnels to hosts over IAP.
- `kubectl`, to talk to a provisioned GEM cluster.
- [Kyverno Chainsaw](https://kyverno.github.io/chainsaw/), to run the end-to-end
  suites in `tests/e2e/`. These require a running cluster. See
  [Kyverno Chainsaw](#kyverno-chainsaw) for how to run them.

See [Getting Started](README.md#getting-started) for the provisioning workflow
and [docs/project-setup.md](docs/project-setup.md) for GCP project
configuration.

### Troubleshooting

| Symptom                                                             | Cause                                                                                      | Fix                                                                                                       |
| :------------------------------------------------------------------ | :----------------------------------------------------------------------------------------- | :-------------------------------------------------------------------------------------------------------- |
| `Missing required tool: <name>` from `run-unit-tests.sh`            | The suite you selected needs a tool that is not on your `PATH`                             | Install it from the table above, or run only the suites you have tooling for                              |
| A pre-commit hook fails with `go: command not found` during install | No Go toolchain on `PATH`                                                                  | Install Go (`go.mod` version or higher), then `pre-commit install --install-hooks` again                  |
| `couldn't resolve module/action 'ansible.posix.sysctl'`             | You installed `ansible-core` instead of `ansible`                                          | `pip uninstall ansible-core && uv tool install ansible`                                                   |
| `terraform_validate` fails on a fresh clone                         | The module has no `.terraform` directory yet                                               | Run the initialization loop in [Initialize the Terraform modules](#initialize-the-terraform-modules)      |
| Your commit is rejected before the editor opens                     | The message is not a [Conventional Commit](https://www.conventionalcommits.org/en/v1.0.0/) | Prefix the subject with a type, for example `docs(contributing): add detail on conventional commits`      |
| Unit tests run on `git push` and you did not expect it              | The pre-push hooks are installed and working as intended                                   | Run `./scripts/run-unit-tests.sh` before pushing, or `git push --no-verify` for a work-in-progress branch |
| The first `pre-commit run --all-files` takes several minutes        | Hook environments are being built, including four Go binaries                              | Wait it out once. Later runs read from `~/.cache/pre-commit`                                              |

## Testing

GEM has two tiers of tests. The unit suites mock their providers, create
nothing, and need no GCP credentials so they run anywhere. The end-to-end test
suites assert GDC behavior on a live cluster, so they need a built GEM
environment to run against.

[Verify your setup](#verify-your-setup) covers running the unit suites through
`scripts/run-unit-tests.sh`. The sections below cover what each tool does and
the configuration that differs from its defaults.

### Kyverno Chainsaw

[Chainsaw](https://kyverno.github.io/chainsaw/) drives the end-to-end suites in
`tests/e2e/`. They validate that a GEM cluster enforces the constraints and
behaviors of a real GDC Connected environment.

Chainsaw talks to whatever your current kubeconfig context points at, so set
that deliberately before you run anything.
[Local Access via GKE Connect Gateway](README.md#local-access-via-gke-connect-gateway)
covers pointing `kubectl` at a GEM cluster.

```bash
cd ${REPO_ROOT}/tests/e2e

# Run everything
chainsaw test --config chainsaw-configuration.yaml

# Run one area, while iterating
chainsaw test --config chainsaw-configuration.yaml storage
```

`tests/e2e/chainsaw-configuration.yaml` applies to every test suite. Three of
its settings are worth knowing before you debug a failure:

- `skipDelete: false` instructs Chainsaw to delete all resources it created
  during a test run, including after a failed assertion. Pass `--skip-delete` to
  leave the resources in place when you need to inspect why something failed,
  and clean up after yourself afterwards.
- The per-operation timeouts are raised well above Chainsaw's defaults, because
  some GEM resources are slow to converge. A `VirtualMachine` or a
  MetalLB-backed Service can take minutes to become ready. If you add a test
  that waits on something slower still, set a timeout on that operation rather
  than raising the global value.
- `parallel: 2` limits how many tests run in parallel. This is set to a lower
  value to avoid hitting rate limits on the `kube-apiserver`.

Some e2e test suites need more than a default cluster.
[docs/secondary-networks.md](docs/secondary-networks.md) covers the ones under
`tests/e2e/secondary-networks/`, which expect secondary networks to be
configured first.

### Terraform

`terraform test` runs against temporary copies of the four modules under
`terraform/` (`cluster`, `foundation`, `admin-workstation`, and `cloudbuild`)
with `mock_provider "google"`, so it plans against fake resources. It needs no
credentials and no state bucket, and it creates nothing in GCP. The tests live
in `terraform/tests/` and assert resource configurations, variable validations,
and outputs across all modules.

### Ansible

The suites in `ansible/tests/` are playbooks run in check mode. They assert
template rendering, parameter validation, VXLAN configuration, and role task
execution without connecting to a remote host, which is what makes them safe on
a machine that has no GEM environment.

### Python

The API tests use `pytest` and live in `api/tests/`. An autouse fixture in
`api/tests/conftest.py` enables mock mode, points the log directory at a
temporary path, pins the project and zone to test values. The pytest suite
therefore never shells out to Terraform or Ansible, and never picks up your real
project configuration.

### Go

`operators/gem-network-operator` uses the standard Go toolchain. Its controller
tests build a controller-runtime fake client rather than standing up an API
server, so there are no `envtest` binaries to install and `go test ./...` works
on a clean checkout.

## Contribution process

### Before you open a pull request

- Ensure that all pre-commits pass. The same precommit checks are run through
  Github workflows for each PR, and subsequent push to an open PR. These
  pre-commit checks run automatically if you've already
  [installed the Git hooks](#install-the-git-hooks). You can manually run all
  pre-commit checks through `pre-commit run --all-files`.

- If your feature or bug fix changes substantial functionality, ensure the
  project documentation is updated to match.

- The formatters settle most style questions for you.
  [docs/style.md](docs/style.md) covers the rest, meaning the places where GEM
  departs from a language's usual conventions.

### Code reviews

All submissions, including those from project members, require review. Code
changes are accepted through
[GitHub pull requests](https://docs.github.com/articles/about-pull-requests).

Give the pull request a
[Conventional Commits](https://www.conventionalcommits.org/) title. A
non-conforming title will fail presubmit checks.

Pull requests are squash merged, so the title becomes the commit subject, and
`release-please` turns it into the release note entry in both `CHANGELOG.md` and
the GitHub release, attributed to you. The type you choose decides which section
it lands in:

| Type             | Section                   |
| :--------------- | :------------------------ |
| `feat`           | Features                  |
| `fix`            | Bug Fixes                 |
| `perf`           | Performance Improvements  |
| `refactor`       | Code Refactoring          |
| `docs`           | Documentation             |
| `test`           | Tests                     |
| `build`          | Build System              |
| `ci`             | Continuous Integration    |
| `revert`         | Reverts                   |
| `chore`, `style` | Hidden from release notes |

Write the title for someone reading the release notes later, who has no context
on the pull request.

When approved, a team member submits the change and it merges automatically.

### Versioning

The type you choose also sets the size of the next version bump. A `fix` title
bumps the patch version, a `feat` title bumps the minor version, and a breaking
change bumps the major version.

Mark a breaking change either with a `!` after the type, as in
`feat!: drop support for the 1.9.x control plane`, or with a `BREAKING CHANGE:`
footer at the end of the pull request description. Both work, because pull
requests are squash merged with the description as the commit body, so a footer
written there reaches `release-please` intact. A footer must be the last item in
the PR description.

## Review our Community Guidelines

This project follows
[Google's Open Source Community Guidelines](https://opensource.google/conduct/).
