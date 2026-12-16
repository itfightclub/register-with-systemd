# 4. Socket activation

Monitoring tools want a web address they can ask "are you healthy?". The agent is a Bash script, and Bash cannot listen on a network port. With socket activation it does not have to: systemd listens, and starts a program only when someone connects.

At the end of this chapter, `http://127.0.0.1:8080/healthz` says whether the agent from [chapter 2](02-restart-and-dependencies.md) is running, and nothing extra runs between requests.

## The units

The socket says **where** to listen, and the service says **what** to run for each connection.

[`heartbeat-healthz.socket`](../examples/04-socket-activation/heartbeat-healthz.socket):

```ini
[Unit]
Description=Health check port for the heartbeat agent
Documentation=https://github.com/itfightclub/register-with-systemd

[Socket]
ListenStream=127.0.0.1:8080
Accept=yes
MaxConnections=20

[Install]
WantedBy=sockets.target
```

[`heartbeat-healthz@.service`](../examples/04-socket-activation/heartbeat-healthz@.service):

```ini
[Unit]
Description=Answer one health check request
Documentation=https://github.com/itfightclub/register-with-systemd
CollectMode=inactive-or-failed

[Service]
ExecStart=/usr/local/libexec/heartbeat-healthz
StandardInput=socket
StandardError=journal
DynamicUser=yes
RuntimeMaxSec=10
```

The `@` in the name makes the service a template. systemd starts a separate copy of it for each connection.

The program, [`heartbeat-healthz`](../agent/heartbeat-healthz), knows nothing about networking. It reads a request from standard input, writes the answer to standard output and exits.

## Try it

Install everything with the commands in the example's [README](../examples/04-socket-activation/README.md), then:

```bash
curl -i http://127.0.0.1:8080/healthz
```

The answer is `200 OK`. Stop the agent and ask again, and it is `503 Service Unavailable`. The health check still answers, because it does not depend on the thing it checks.

**Enable the socket, not the service.** To see the sockets systemd is listening on:

```bash
systemctl list-sockets
```

## Why each directive is there

In the socket ([systemd.socket](https://www.freedesktop.org/software/systemd/man/latest/systemd.socket.html)):

- **`ListenStream=127.0.0.1:8080`** accepts TCP connections from this machine only. `ListenStream=8080` would accept them from anywhere the firewall allows. Do not do that with a small script like this one; put a real web server in front.
- **`Accept=yes`** makes systemd accept each connection and start one copy of the service for it.
- **`MaxConnections=20`** limits how many copies run at the same time. The default is 64.

In the service ([systemd.exec](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html), [systemd.service](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html)):

- **`StandardInput=socket`** connects the program's input to the network connection. Output follows it by default.
- **`StandardError=journal`** is easy to forget. Errors normally go to the same place as output, which here is the client. Without this line, your error messages are sent to whoever made the request.
- **`DynamicUser=yes`** runs the program as a temporary user with no special rights. A program that reads from the network should never run as root. Chapter 5 covers this and more.
- **`RuntimeMaxSec=10`** ends a copy after ten seconds. Without a limit, clients that send their request very slowly could hold all 20 places.
- **`CollectMode=inactive-or-failed`** makes systemd forget copies that failed. Otherwise each one stays in `systemctl --failed` until someone clears it. ([systemd.unit](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html))

## The other kind: `Accept=no`

`Accept=yes` starts a new process for every connection. That is simple and suits rare requests and small scripts, but it is slow for a busy service.

With `Accept=no`, which is the default, systemd starts **one** ordinary service (`name.service`, without the `@`) and hands it the listening socket itself. The program then accepts connections as usual. This is the better choice for most real servers:

- The service can start on the first request, or at boot.
- The socket stays open while the service restarts, so clients wait for a moment instead of being refused.
- The service can use a port below 1024 without being root, because systemd opens it.

The program has to support it by using the socket it is given, as described in [sd_listen_fds](https://www.freedesktop.org/software/systemd/man/latest/sd_listen_fds.html). Many servers and web frameworks do. Bash cannot, so this guide has no example of it.

## When it goes wrong

| What you see | Likely cause |
|---|---|
| The socket fails with `Address already in use` | Another program has the port. `sudo ss -ltnp` shows which |
| The connection opens, then closes with no answer | The program failed, the client sent no complete request within five seconds, or `MaxConnections=` was reached. See `sudo journalctl -u 'heartbeat-healthz@*' -u heartbeat-healthz.socket` |
| The client receives error messages mixed with the answer | `StandardError=journal` is missing |
| It worked, and now every connection is refused | The socket has failed, perhaps with `trigger-limit-hit`. On EL8 and EL9, more than 200 connections in two seconds shuts an `Accept=yes` socket down until you run `sudo systemctl restart heartbeat-healthz.socket`. Change the limit with `TriggerLimitIntervalSec=` and `TriggerLimitBurst=`. EL10 normally avoids this: it slows down new connections first |
| A change to the socket unit has no effect | Run `sudo systemctl daemon-reload`, then restart the socket |

## What was tested

CI checks on AlmaLinux 8, 9 and 10 that:

- the port is open with no handler running, and a request starts one, which is gone afterwards
- `/healthz` answers GET and HEAD requests with 200 while the agent runs and 503 when it is stopped
- the handler does not run as root
- errors go to the journal, and would reach the client without `StandardError=journal`
- slow clients are cut off, and others are still answered meanwhile
- too many connections shut the socket down, using a much lower limit than the default

Not tested: SELinux, `MaxConnections=`, `CollectMode=` on its own, how EL10 slows down connections, and `Accept=no`. Those descriptions rest on the man pages.
