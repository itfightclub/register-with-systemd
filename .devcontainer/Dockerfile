# ------------------------------------------------------------
# Base image - AlmaLinux 9, the middle of the three releases
# this repo supports (8, 9 and 10). EL8's systemd-analyze lacks
# the strict and offline checks used here; CI covers 8 and 10.
# From Quay, because Docker Hub's limit on anonymous downloads
# blocked CI.
# ------------------------------------------------------------
FROM quay.io/almalinuxorg/almalinux:9

# ------------------------------------------------------------
# Args/Variables
# ------------------------------------------------------------
ARG USERNAME=rws
ARG USER_UID=1000
ARG USER_GID=$USER_UID

# ------------------------------------------------------------
# Install any & all packages in one action
# EPEL is needed for gh and ShellCheck only.
# ------------------------------------------------------------
RUN dnf -y install epel-release \
    && dnf -y install --setopt=install_weak_deps=False \
        bash ca-certificates curl-minimal gh git gnupg2 golang jq less \
        man-db nano procps-ng rpm-build rpm-sign rpmlint shadow-utils \
        ShellCheck sudo systemd systemd-rpm-macros tar tree util-linux \
    && dnf clean all

# Reasoning:
    # bash = interactive dev work and the registration script
    # ca-certificates, curl-minimal = downloads over HTTPS; curl the agent's /status
    # gh = reads CI results and logs; log in by hand, never in this file
    # git = version control inside the container
    # gnupg2, rpm-sign = sign the fake-edr RPM with a throwaway key, as a vendor would
    # golang = builds fake-edr (AlmaLinux's packaged Go, so no Docker Hub pull)
    # jq = read /status JSON in tests
    # less = interactive dev work
    # man-db = manual pages
    # nano = git commit editor
    # procps-ng = ps, used by dev tools and VS Code
    # rpm-build, rpmlint = build both RPMs, then lint the specs
    # shadow-utils = groupadd/useradd below
    # ShellCheck = lint shell scripts (also used by a Claude Code hook)
    # sudo = changes while developing
    # systemd = systemd-analyze verify/security on unit files (systemd is not PID 1 here)
    # systemd-rpm-macros = %systemd_post, %_unitdir and friends for rpmbuild
    # tar = unpacks the pinned tools below
    # tree = documentation & dev work
    # util-linux = logger, for structured journald entries from Bash

# ------------------------------------------------------------
# Tools that EL9 and EPEL do not package, at pinned versions,
# checksum-verified. Bump each version and its checksums together.
# actionlint = lint GitHub Actions workflows
# golangci-lint = Go linter
# ------------------------------------------------------------
ARG ACTIONLINT_VERSION=1.7.12
ARG GOLANGCI_LINT_VERSION=2.16.0
RUN set -eux; \
    case "$(uname -m)" in \
        x86_64)  arch=amd64; \
                 al_sum=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8; \
                 gl_sum=9bb2f6f4a1d527a30f4dbf185efcb6435e86578f3bef62eb0a476467ca15e758 ;; \
        aarch64) arch=arm64; \
                 al_sum=325e971b6ba9bfa504672e29be93c24981eeb1c07576d730e9f7c8805afff0c6; \
                 gl_sum=528fd13315d32c624407cbd1f8e0193cbb469c3911ff5c998fbc5a40091e1066 ;; \
        *) echo "unsupported architecture: $(uname -m)" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/actionlint.tar.gz \
        "https://github.com/rhysd/actionlint/releases/download/v${ACTIONLINT_VERSION}/actionlint_${ACTIONLINT_VERSION}_linux_${arch}.tar.gz"; \
    echo "${al_sum}  /tmp/actionlint.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/actionlint.tar.gz -C /usr/local/bin actionlint; \
    gl_name="golangci-lint-${GOLANGCI_LINT_VERSION}-linux-${arch}"; \
    curl -fsSL -o /tmp/gl.tar.gz \
        "https://github.com/golangci/golangci-lint/releases/download/v${GOLANGCI_LINT_VERSION}/${gl_name}.tar.gz"; \
    echo "${gl_sum}  /tmp/gl.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/gl.tar.gz -C /tmp; \
    install -m 0755 "/tmp/${gl_name}/golangci-lint" /usr/local/bin/golangci-lint; \
    rm -rf /tmp/actionlint.tar.gz /tmp/gl.tar.gz "/tmp/${gl_name}"; \
    actionlint -version; golangci-lint version

# ------------------------------------------------------------
# Give the $USERNAME password-less sudo.
# ------------------------------------------------------------
RUN groupadd --gid $USER_GID $USERNAME \
    && useradd --uid $USER_UID --gid $USER_GID -m -s /bin/bash $USERNAME \
    && echo "$USERNAME ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/$USERNAME \
    && chmod 0440 /etc/sudoers.d/$USERNAME

# ------------------------------------------------------------
# Working directory for the source code (will be bind-mounted)
# ------------------------------------------------------------
WORKDIR /workspace

# ------------------------------------------------------------
# Declare that the container expects a volume at the user home.
# This is only documentation - the actual named volume is attached
# via devcontainer.json.  Declaring it here prevents Docker from
# creating an anonymous volume if the container is started without
# the explicit -v flag.
# ------------------------------------------------------------
VOLUME ["/home/$USERNAME"]

# ------------------------------------------------------------
# Switch to the non-root user for everything that runs later
# ------------------------------------------------------------
USER $USERNAME

# Keep the container alive so VS Code can attach
CMD ["sleep", "infinity"]
