%global debug_package %{nil}

Name:           fake-edr-register
Version:        1.0.0
Release:        %{?release_number}%{!?release_number:1}%{?dist}
Summary:        Register the fake-edr agent at first boot, without changing its package
License:        MIT
URL:            https://github.com/itfightclub/register-with-systemd
Source0:        fake-edr-register
Source1:        fake-edr-register.service
Source2:        10-fake-edr-register.conf
Source3:        token
Source4:        LICENSE
Source5:        README.md
BuildArch:      noarch
# Built on each release, so these macros match the systemd it installs on.
%if 0%{?rhel} >= 9
BuildRequires:  systemd-rpm-macros
%else
BuildRequires:  systemd
%endif
Requires:       fake-edr
Requires:       bash
Requires:       util-linux
Requires(post): fake-edr
Requires(post): systemd
Requires(preun): systemd
Requires(postun): systemd

%description
Registers the fake-edr agent once per machine, before the agent starts. It
adds its own one-shot service and a drop-in for fake-edr.service under
/etc/systemd/system, and never changes a file the fake-edr package owns.

%prep
%setup -q -c -T
cp -p %{SOURCE4} %{SOURCE5} .

%build
# Nothing to build.

%install
install -D -m 0755 %{SOURCE0} %{buildroot}%{_libexecdir}/fake-edr-register/fake-edr-register
install -D -m 0644 %{SOURCE1} %{buildroot}%{_unitdir}/fake-edr-register.service
install -D -m 0644 %{SOURCE2} %{buildroot}%{_sysconfdir}/systemd/system/fake-edr.service.d/10-fake-edr-register.conf
install -D -m 0600 %{SOURCE3} %{buildroot}%{_sysconfdir}/fake-edr-register/token
install -d -m 0700 %{buildroot}%{_sharedstatedir}/fake-edr-register
touch %{buildroot}%{_sharedstatedir}/fake-edr-register/registered

%post
%systemd_post fake-edr-register.service
if [ "$1" -eq 1 ]; then
    # First install. Enable both units, so the registration and then the
    # agent run at every boot. Start only the registration, and only when
    # systemd is running: the agent starts at the next boot or when an admin
    # starts it. An image build has no running systemd, so it only enables,
    # and registration happens at first boot.
    if [ -d /run/systemd/system ]; then
        systemctl daemon-reload >/dev/null 2>&1 || :
        for unit in fake-edr-register.service fake-edr.service; do
            systemctl is-enabled --quiet "$unit" 2>/dev/null || systemctl enable --quiet "$unit" || :
        done
        systemctl start --no-block fake-edr-register.service || :
        echo "fake-edr-register: registration started; see journalctl -u fake-edr-register"
    elif command -v systemctl >/dev/null 2>&1; then
        systemctl enable --quiet fake-edr-register.service fake-edr.service >/dev/null 2>&1 || :
        echo "fake-edr-register: systemd is not running: registration will happen at first boot"
    else
        echo "fake-edr-register: systemd was not found: nothing was enabled or started"
    fi
elif [ -d /run/systemd/system ]; then
    # Upgrade: pick up changed units. Nothing is restarted or registered again.
    systemctl daemon-reload >/dev/null 2>&1 || :
fi

%preun
if [ "$1" -eq 0 ]; then
    # Removal. The agent keeps running and stays registered: only disable the
    # registration service here. Stopping it now would also stop
    # fake-edr.service, because of the Requires= in the drop-in; the postun
    # scriptlet stops it once the drop-in is gone.
    systemctl --no-reload disable fake-edr-register.service >/dev/null 2>&1 || :
fi
# To stop the agent as well when this package is removed, replace the block
# above with the standard macro:
# %%systemd_preun fake-edr-register.service

%postun
if [ -d /run/systemd/system ]; then
    # Forget the removed drop-in and unit, or read the new ones on upgrade.
    systemctl daemon-reload >/dev/null 2>&1 || :
    if [ "$1" -eq 0 ]; then
        # The drop-in is gone now, so the agent no longer requires the
        # registration service: stopping it cannot stop the agent. Without
        # this it would stay "active" without a unit file until the reboot.
        systemctl stop fake-edr-register.service >/dev/null 2>&1 || :
    fi
fi
# Without restart: restarting the registration service would restart the
# agent through Requires= and run the registration again.
%systemd_postun fake-edr-register.service

%files
%license LICENSE
%doc README.md
%dir %{_libexecdir}/fake-edr-register
%{_libexecdir}/fake-edr-register/fake-edr-register
%{_unitdir}/fake-edr-register.service
%dir %{_sysconfdir}/systemd/system/fake-edr.service.d
%config(noreplace) %{_sysconfdir}/systemd/system/fake-edr.service.d/10-fake-edr-register.conf
%dir %{_sysconfdir}/fake-edr-register
%config(noreplace) %attr(0600,root,root) %{_sysconfdir}/fake-edr-register/token
%dir %attr(0700,root,root) %{_sharedstatedir}/fake-edr-register
# Written by the script at registration; listed so removal deletes it.
%ghost %attr(0600,root,root) %{_sharedstatedir}/fake-edr-register/registered

%changelog
* Tue Dec 22 2026 register-with-systemd demo <noreply@example.invalid> - 1.0.0-1
- First package
