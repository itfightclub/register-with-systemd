# The static binaries are built before rpmbuild runs (scripts/build-rpms.sh),
# the way a vendor ships prebuilt binaries. They carry no debug information.
%global debug_package %{nil}
# EL8's rpm cannot read EL9's default zstd payload. With xz, one package
# installs on EL8, 9 and 10.
%global _binary_payload w9.xzdio

Name:           fake-edr
Version:        1.0.0
Release:        %{?release_number}%{!?release_number:1}
Summary:        Demo security agent standing in for a vendor-signed package
License:        MIT
URL:            https://github.com/itfightclub/register-with-systemd
Source0:        fake-edr
Source1:        fake-edrctl
Source2:        fake-edr.service
Source3:        fake-edr.conf
Source4:        LICENSE
Source5:        VENDOR.md
ExclusiveArch:  x86_64 aarch64
BuildRequires:  systemd-rpm-macros
%{?systemd_requires}

%description
fake-edr is a demo agent. It writes a heartbeat to the journal, serves its
status on 127.0.0.1:47800, and can be registered with a demo token. It
stands in for a third-party agent that ships as a signed vendor package.

The package installs the agent without enabling or starting it.

%prep
%setup -q -c -T
cp -p %{SOURCE4} %{SOURCE5} .

%build
# Nothing to compile.

%install
install -D -m 0755 %{SOURCE0} %{buildroot}/opt/fake-edr/bin/fake-edr
install -D -m 0755 %{SOURCE1} %{buildroot}/opt/fake-edr/bin/fake-edrctl
install -d -m 0755 %{buildroot}%{_bindir}
ln -s ../../opt/fake-edr/bin/fake-edrctl %{buildroot}%{_bindir}/fake-edrctl
install -D -m 0644 %{SOURCE2} %{buildroot}%{_unitdir}/fake-edr.service
install -D -m 0600 %{SOURCE3} %{buildroot}%{_sysconfdir}/fake-edr/fake-edr.conf
install -d -m 0700 %{buildroot}%{_sharedstatedir}/fake-edr

%post
# Follows the system's presets, which leave third-party units disabled: the
# agent is installed, but neither enabled nor started.
%systemd_post fake-edr.service

%preun
%systemd_preun fake-edr.service

%postun
# Reload first, so that a restart on upgrade uses the new unit, and a removed
# unit is forgotten.
systemctl daemon-reload >/dev/null 2>&1 || :
%systemd_postun_with_restart fake-edr.service

%files
%license LICENSE
%doc VENDOR.md
%dir /opt/fake-edr
%dir /opt/fake-edr/bin
/opt/fake-edr/bin/fake-edr
/opt/fake-edr/bin/fake-edrctl
%{_bindir}/fake-edrctl
%{_unitdir}/fake-edr.service
%dir %{_sysconfdir}/fake-edr
%config(noreplace) %attr(0600,root,root) %{_sysconfdir}/fake-edr/fake-edr.conf
%dir %attr(0700,root,root) %{_sharedstatedir}/fake-edr

%changelog
* Tue Dec 22 2026 register-with-systemd demo <noreply@example.invalid> - 1.0.0-1
- First package
