# shellcheck shell=bash
# Helpers for the scripts that drive podman on the GitHub runner
# (run-live.sh, run-golden-image.sh). Source this file; do not run it.

# Wait until systemd in container NAME has finished booting. "degraded" is
# normal in a container: some hardware-related units cannot start.
wait_for_boot() { # NAME
    local state=unknown
    for _ in {1..90}; do
        state=$(sudo podman exec "$1" systemctl is-system-running 2>/dev/null || true)
        [[ $state == running || $state == degraded ]] && break
        sleep 1
    done
    echo "systemd state after boot ($1): ${state:-none}"
    if [[ $state != running && $state != degraded ]]; then
        echo "FAIL: systemd did not finish booting in $1" >&2
        return 1
    fi
}

# Failed units and the end of the journal of container NAME, for a failed run.
diagnose() { # NAME
    echo "== failed units ($1)"
    sudo podman exec "$1" systemctl --no-pager --failed || true
    echo "== journal ($1)"
    sudo podman exec "$1" journalctl --no-pager -n 200 || true
}

# Test-only tools in container NAME, from the release's own repositories. The
# others are expected in the images; say so plainly if one is missing.
add_test_tools() { # NAME
    sudo podman exec "$1" dnf -y -q install jq util-linux >/dev/null
    local tool
    for tool in curl find flock jq; do
        if ! sudo podman exec "$1" sh -c "command -v $tool" >/dev/null; then
            echo "FAIL: $tool is missing in container $1" >&2
            exit 1
        fi
    done
}
