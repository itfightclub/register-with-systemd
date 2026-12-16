# A Bash script has no debug information to extract.
%global debug_package %{nil}

Name:           heartbeat-agent
Version:        0.1.0
Release:        1%{?dist}
Summary:        Small example agent that runs under systemd
License:        MIT
URL:            https://github.com/itfightclub/register-with-systemd
Source0:        heartbeat-agent
Source1:        heartbeat-agent.service
Source2:        heartbeat-agent.env
Source3:        hardening-el9.conf
Source4:        LICENSE
BuildArch:      noarch
BuildRequires:  systemd-rpm-macros
%{?systemd_requires}

%description
A tiny agent that logs a heartbeat every few seconds. It shows how to package
your own program together with its systemd unit.

%prep
%setup -q -c -T
cp -p %{SOURCE4} .

%build
# Nothing to compile.

%install
install -D -m 0755 %{SOURCE0} %{buildroot}%{_libexecdir}/heartbeat-agent
install -D -m 0644 %{SOURCE1} %{buildroot}%{_unitdir}/heartbeat-agent.service
install -D -m 0644 %{SOURCE2} %{buildroot}%{_sysconfdir}/sysconfig/heartbeat-agent
%if 0%{?rhel} >= 9
install -D -m 0644 %{SOURCE3} %{buildroot}%{_unitdir}/heartbeat-agent.service.d/hardening-el9.conf
%endif

%post
%systemd_post heartbeat-agent.service

%preun
%systemd_preun heartbeat-agent.service

%postun
# EL8 would restart the service before it reads the new unit, and EL9 and EL10
# would remember a removed unit.
systemctl daemon-reload >/dev/null 2>&1 || :
%systemd_postun_with_restart heartbeat-agent.service

%files
%license LICENSE
%{_libexecdir}/heartbeat-agent
%{_unitdir}/heartbeat-agent.service
%if 0%{?rhel} >= 9
%dir %{_unitdir}/heartbeat-agent.service.d
%{_unitdir}/heartbeat-agent.service.d/hardening-el9.conf
%endif
%config(noreplace) %{_sysconfdir}/sysconfig/heartbeat-agent

%changelog
* Wed Dec 16 2026 IT Fight Club - 0.1.0-1
- First package
