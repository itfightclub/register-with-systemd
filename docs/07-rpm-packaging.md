# 7. RPM packaging

So far every chapter has copied files into place by hand. That gets old with the second machine, and nobody remembers what to delete later. This chapter puts the hardened agent from [chapter 5](05-hardening.md) into an RPM package, so that `dnf` can install, upgrade and remove it, and the service does the right thing each time.

## What goes where

A package owns different places than you do:

| What | By hand | In a package |
|---|---|---|
| Program | `/usr/local/libexec` | `/usr/libexec` |
| Unit | `/etc/systemd/system` | `/usr/lib/systemd/system` |
| Settings | `/etc/sysconfig` | `/etc/sysconfig`, marked as configuration |

`/etc/systemd/system` belongs to the administrator and takes priority. To change a packaged unit, run `sudo systemctl edit heartbeat-agent.service`. It creates a drop-in in `/etc`, which upgrades leave alone.

## The spec file

A spec file is the recipe for a package. This is [`heartbeat-agent.spec`](../examples/07-rpm-packaging/heartbeat-agent.spec):

```spec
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
```

The unit is the one from chapter 5 with the new program path.

## Try it

The example's [README](../examples/07-rpm-packaging/README.md) has the commands to build, install, upgrade and remove it. After installing, check the service:

```bash
systemctl status heartbeat-agent.service
```

It is **disabled and not running**. That is on purpose, and the next section explains why.

## Why each part is there

### The three scriptlets

A scriptlet is a piece of shell that RPM runs while it installs or removes a package. The `%systemd_` macros write them for you:

| Section | Macro | Install | Upgrade | Removal |
|---|---|---|---|---|
| `%post` | `%systemd_post` | Enables the service if the machine's policy says so | Nothing | |
| `%preun` | `%systemd_preun` | | Nothing | Stops and disables the service |
| `%postun` | `%systemd_postun_with_restart` | | Restarts the service if it is running | Nothing |

- **The policy is called a preset.** On EL, presets leave a service disabled unless it is on a list. Even an enabled service is not started on install. To have your own machines enable it, put `enable heartbeat-agent.service` in `/etc/systemd/system-preset/50-heartbeat.preset` before you install the package. ([systemd.preset](https://www.freedesktop.org/software/systemd/man/latest/systemd.preset.html))
- **Upgrades respect your choices.** An enabled service stays enabled, and a stopped one stays stopped.
- **`%systemd_postun` without `_with_restart` does nothing at all.** With the plain macro, the old program keeps running after an upgrade until someone restarts it. Use it only if a restart would do harm, and then tell your users to restart the service themselves.
- **`systemctl daemon-reload` in `%postun` closes two gaps.** systemd's own package also reloads when unit files change, but not always at the right time. On EL8 it reloads only after the restart, so an upgrade would start your new program with the old unit. On EL9 and EL10 it does not reload after a removal, so systemd would remember the deleted unit until the next reload. The `|| :` at the end keeps a failure here from disturbing the upgrade, for example in a container image where systemd is not running.

On an upgrade, `%postun` comes from the **old** package. If you fix a mistake there, the fix works from the upgrade after next.

### The other lines

- **`BuildRequires: systemd-rpm-macros`** provides the macros. Without it, the build can succeed and leave the literal text `%systemd_post` in the package. `build.sh` checks for that.
- **`%{?systemd_requires}`** makes sure that systemd is installed before the scriptlets run.
- **`%{?dist}`** adds `.el8`, `.el9` or `.el10` to the file name. Build one package for each release, even for a script: the macros expand differently, and `%if 0%{?rhel} >= 9` adds the extra hardening file only where systemd knows its directives.
- **`%config(noreplace)`** protects changed settings. If the administrator edited the file and the new version has different defaults, the edited file stays and the new one is saved next to it as `.rpmnew`. On removal, an edited file is kept as `.rpmsave`.
- **`%dir`** makes the package own the drop-in directory, so that removal deletes it.
- **`BuildArch: noarch`** means that the package runs on any processor. Leave it out for a compiled program, together with the `debug_package` line.

There is no line that creates a user, because `DynamicUser=yes` makes one while the service runs. If your service needs a permanent user, the package must create it before the files are installed.

## When it goes wrong

| What you see | Likely cause |
|---|---|
| The package is installed, but the service does not run | Normal. Run `systemctl enable --now` |
| The old version keeps running after an upgrade | The package uses `%systemd_postun`, or a copy of the unit in `/etc/systemd/system` hides the packaged one. `systemctl cat heartbeat-agent.service` shows which file is used |
| `%systemd_post` appears in an error, or `fg: no job control` | The package was built without `systemd-rpm-macros`. Check with `rpm -qp --scripts FILE.rpm` |
| `Installed (but unpackaged) file(s) found` while building | A file was installed in `%install` but is not listed in `%files` |
| A new default setting has no effect | Compare the settings file with its `.rpmnew` |

## Differences between EL 8, 9 and 10

EL8 restarts the service in the middle of the transaction. EL9 and EL10 only mark it, and systemd's package restarts all marked services at the end. With the extra `daemon-reload`, the result is the same.

## What was tested

CI builds the package on AlmaLinux 8, 9 and 10, installs it in a clean container of the same release, and checks that:

- after installing, the service is stopped, and it is enabled only if a preset says so
- the extra hardening is there on EL9 and EL10 only
- an upgrade restarts a running service, with the new program, the new unit and the old settings
- changing the version leaves a stopped service stopped, and an enabled one enabled
- removal stops the service, makes systemd forget it, and deletes everything except the changed settings

Not tested: SELinux and signing. These packages are not signed. If you share yours through a repository, sign them.

## Further reading

- [Fedora packaging guidelines: scriptlets](https://docs.fedoraproject.org/en-US/packaging-guidelines/Scriptlets/), which EL packages follow too
- [RPM: spec file format](https://rpm-software-management.github.io/rpm/manual/spec.html)
- [daemon](https://www.freedesktop.org/software/systemd/man/latest/daemon.html), the section on installing units
