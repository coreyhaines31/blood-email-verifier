# blood-email-verifier

An open-source email verification engine written in [Blood](https://github.com/anomalyco/blood). It is one small binary, `email-verifier`, that checks an address on your own machine:

- **Syntax**: RFC 5321/5322 dot-atom addresses, with length limits.
- **Domain**: whether the domain exists.
- **Mail servers**: MX records, the domain's own address when it has no MX (RFC 5321 §5.1), and null MX (RFC 7505).
- **Disposable domains**: matches against a bundled list of 12,730 disposable-email domains.
- **Mailbox**: an SMTP `RCPT TO` probe that asks the domain's mail server whether it accepts the address. It **never sends a message**. When the server offers STARTTLS, the probe switches to TLS first.

It prints a readable report or JSON. There are no accounts, no hosted service, no paid APIs, no analytics and no tracking. The only network traffic goes to your nameserver and to the domain's own mail servers.

> [!WARNING]
> **Blood is pre-alpha** and changes a lot, with no backward compatibility before 1.0. This project pins Blood **0.0.23** and may need changes to build on later versions. Treat this verifier as a v1 tool, not production infrastructure.

## Build

You need the Blood toolchain and Clang 16 or newer, on macOS 15+ (Apple Silicon) or Linux (x86-64 or arm64).

```sh
# Install Blood (see https://github.com/anomalyco/blood#get-started)
curl -fsSLO https://github.com/anomalyco/blood/raw/HEAD/tools/install/install.sh && sh install.sh
export PATH="$HOME/.blood/bin:$PATH"
blood toolchain install 0.0.23   # the version package.blood pins

# Build the binary
git clone https://github.com/coreyhaines31/blood-email-verifier
cd blood-email-verifier
blood build email_verifier.main -o email-verifier
```

## Run

```sh
./email-verifier someone@example.org
./email-verifier --json someone@example.org other@example.net
./email-verifier --no-smtp someone@example.org   # syntax, DNS and disposable checks only
```

A typical report:

```text
no-such-user-7f3a9c@gmail.com
  verdict      UNDELIVERABLE
  reason       the mail server rejected the address (550 5.1.1 The email account that you tried to reach does not exist. ...)
  syntax       valid
  domain       exists; mail servers from MX records
  mail servers 5 gmail-smtp-in.l.google.com  173.194.43.27, 2607:f8b0:400e:c0c::1b
               10 alt1.gmail-smtp-in.l.google.com  142.250.101.26, 2607:f8b0:4023:c06::1b
               ...
  disposable   no
  mailbox      rejected by gmail-smtp-in.l.google.com: 550 5.1.1 The email account that you tried to reach does not exist. ...
  catch-all    not checked
  tls          STARTTLS (TLS 1.3, certificate verified)
  attempts     gmail-smtp-in.l.google.com (173.194.43.27:25): RCPT TO: 550 5.1.1 ...
```

With `--json`, one address prints one object and several print an array. Each object has `address`, `verdict` and `reason`, plus `syntax`, `domain` (with `mail_servers`), `disposable` and `smtp` (with `mailbox`, `catch_all`, `tls`, the deciding `reply`, and every connection `attempt`).

### Options

| Option | Meaning |
|---|---|
| `--json` | Print JSON instead of text |
| `--no-smtp` | Skip the SMTP probe |
| `--no-catch-all` | Skip the random-address catch-all check |
| `--dns-server IP[:PORT]` | Nameserver to ask. Default: the first IPv4 `nameserver` in `/etc/resolv.conf` |
| `--helo NAME` | Name to give in `EHLO`. Default: this machine's hostname when it's a fully qualified name (not `localhost`), else `verifier.local`. Servers trust a name with matching forward and reverse DNS, so use a host name you control |
| `--from ADDRESS` | `MAIL FROM` address. Default: the null sender `<>` |
| `--smtp-port PORT` | Default: 25 |
| `--timeout SECONDS` | Limit for each network step. Default: 10 |

### Verdicts and exit status

| Verdict | When |
|---|---|
| `deliverable` | The mail server accepted the address and rejected a random address at the same domain |
| `undeliverable` | Bad syntax, no such domain, null MX, no mail servers, or the server rejected the mailbox |
| `risky` | The domain is on the disposable list and nothing made it undeliverable |
| `unknown` | Anything the verifier can't confirm, below |

`unknown` covers a **catch-all** domain (the server also accepted the random address, so its yes means nothing), **greylisting** and other temporary failures (try again in a few minutes), policy blocks such as `5.7.1`, timeouts, unreachable servers, DNS failures, and `--no-smtp`. The verifier reports what the server said and never upgrades a guess to `deliverable`.

The exit status is 0 when every address is deliverable, 1 when any is undeliverable, 2 otherwise, and 64 for a usage error.

## How the SMTP probe behaves

For each MX host in preference order (up to 3 hosts, 2 addresses each), the probe connects, reads the greeting, and sends `EHLO` (falling back to `HELO`), `MAIL FROM`, `RCPT TO:<address>` and, if that's accepted, `RCPT TO:<verify-probe-random@domain>` for the catch-all check. It ends with `QUIT`. It never sends `DATA`, so no message can be delivered.

If the `EHLO` reply lists `STARTTLS`, the probe sends `STARTTLS`, switches to TLS 1.3, checks the server's certificate against the system's CAs and the MX host name, and says `EHLO` again before `MAIL FROM` (RFC 3207). The `tls` field says how that went:

| `tls` | Meaning |
|---|---|
| `encrypted` | `MAIL FROM` and `RCPT TO` went over TLS 1.3 with a verified certificate |
| `not_offered` | The server didn't offer STARTTLS, so the probe ran without encryption |
| `refused` | The server offered STARTTLS but refused it, so the probe went on without encryption |
| `failed` | The handshake failed (an untrusted certificate, a name mismatch, or a server without TLS 1.3), so the probe reconnected and ran without encryption. `attempts` says why |
| `not_checked` | No session got as far as `EHLO` |

Some things to know before you run it at volume:

- **Many networks block outbound port 25**, including most home ISPs and many cloud providers. You'll see `unreachable` with `connection refused` or a timeout in `attempts`.
- **Mail providers rate-limit and blocklist probing IPs.** Probe slowly, set `--helo` to a name with matching forward and reverse DNS, and only check addresses you have a reason to check.
- **Some providers accept every `RCPT` and bounce later**, and some always say yes or always refuse probes. Those come out `unknown` or `blocked`, by design.

## Tests

```sh
blood test                           # unit and end-to-end tests
blood build email_verifier.main -o email-verifier && sh tests/cli_smoke.sh ./email-verifier
```

GitHub Actions runs `blood check`, `blood lint`, `blood test`, the build and the smoke test with the pinned toolchain on every push and pull request.

The tests never touch the internet and never send mail. End-to-end tests start a fake nameserver (UDP, plus TCP for truncated answers) and a scripted fake SMTP server on loopback in forked tasks, then run the real resolver and probe against them. They cover accepted, rejected, catch-all, greylisted, refused, silent, garbled and unreachable servers, MX fallback, NXDOMAIN, null MX, implicit MX, SERVFAIL and timeouts. The fake SMTP server can offer STARTTLS with a throwaway test certificate (`sh tools/gen_test_certs.sh` remakes it), and the tests cover an encrypted session, an untrusted certificate, a name mismatch, a refused STARTTLS, and replies injected before the handshake. The fake SMTP server records every command, and the tests check that `DATA` never appears.

## Limitations in v1

- Quoted local parts (`"john doe"@example.com`), IP-literal domains and internationalized (non-ASCII) addresses are refused as unsupported.
- STARTTLS is opportunistic, as it is between mail servers: when TLS fails, the probe falls back to plain text, so someone on the network path can force an unencrypted check. It speaks TLS 1.3 only, using Blood's own TLS library, which is pre-alpha and unaudited.
- Only IPv4 nameservers are read from `/etc/resolv.conf`; pass `--dns-server` otherwise. DNS replies aren't DNSSEC-validated.
- Addresses are checked one after another, not in parallel.

## The disposable-domain list

`data/disposable_domains.txt` is the CC0 list from [disposable-email-domains](https://github.com/disposable-email-domains/disposable-email-domains), pinned to a commit in [`data/README.md`](data/README.md). `sh tools/gen_disposable.sh` compiles it into `src/disposable_list.blood`, so the binary needs no data files. A domain matches when it or a parent domain is listed (`x.mailinator.com` matches `mailinator.com`).

## Layout

| Path | What it does |
|---|---|
| `src/address.blood` | Syntax checks |
| `src/disposable.blood` | Disposable-domain matching (list in `src/disposable_list.blood`) |
| `src/dns.blood` | DNS wire format |
| `src/resolver.blood` | UDP/TCP stub resolver and mail routing |
| `src/netio.blood` | Sockets with time limits, and the switch to TLS for STARTTLS |
| `src/smtp.blood` | SMTP reply parser and RCPT probe |
| `src/verify.blood` | Runs the checks, decides the verdict, builds the report |
| `src/render.blood`, `src/main.blood` | Text output and the command line |
| `src/testkit/` | Fake nameserver, fake SMTP server and test TLS certificate for tests |

## License

MIT. See [LICENSE](LICENSE). The bundled disposable-domain list is CC0 1.0.

## Hosted verification

This checks syntax, domain, mail servers, disposable domains, and whether a mailbox accepts mail. For hosted verification, including catch-all and reputation checks, see [Truelist](https://truelist.io).

## Other Blood primitives

Other small open-source tools in the same set of Blood primitives:

- [blood-analytics](https://github.com/coreyhaines31/blood-analytics): a small self-hosted collector for pageviews and custom events
- [blood-seo-crawler](https://github.com/coreyhaines31/blood-seo-crawler): crawls a site and reports SEO problems
- [blood-forms](https://github.com/coreyhaines31/blood-forms): a single-binary endpoint that stores HTML form submissions
- [blood-links](https://github.com/coreyhaines31/blood-links): a short-link and UTM redirector with click reports
- [blood-sitemap](https://github.com/coreyhaines31/blood-sitemap): checks sitemaps and robots.txt, and generates sitemaps
- [blood-structured-data](https://github.com/coreyhaines31/blood-structured-data): checks a page's JSON-LD structured data
- [blood-og-image](https://github.com/coreyhaines31/blood-og-image): writes 1200x630 Open Graph PNG images
- [blood-link-preview](https://github.com/coreyhaines31/blood-link-preview): reads a page's title, description, and Open Graph and Twitter tags
- [blood-uptime](https://github.com/coreyhaines31/blood-uptime): checks a site's status, response time, and TLS certificate expiry
- [blood-webhooks](https://github.com/coreyhaines31/blood-webhooks): stores incoming webhooks and forwards them with retries
- [blood-invoice](https://github.com/coreyhaines31/blood-invoice): renders an invoice PDF from JSON
- [blood-email-auth](https://github.com/coreyhaines31/blood-email-auth): checks a domain's SPF, DMARC, and DKIM records
- [blood-llms-txt](https://github.com/coreyhaines31/blood-llms-txt): checks that a site's llms.txt exists and has the usual shape
