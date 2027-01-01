---
title: HTTPS
description: "Send HTTPS requests from tasks, and take the answers as a whole or in pieces."
order: 45
---

# HTTPS

`cardio.https` lets a task wait for the answer to an HTTPS request while all other tasks go on. It is a package of its own in Cardio's repository, so a program that doesn't need it gets nothing more to trust. It needs Blood 0.0.28 or newer: an older one refuses the lines below, because its `Grant` has no field `source`.

**Not for production yet.** [Blood's release notes](https://github.com/anomalyco/blood/releases/tag/v0.0.29) call its TLS and crypto packages and their bindings unaudited, and advise against using them in production. `cardio.https` is built on them.

## Add it

Put this into your `package.blood`, and run `blood pkg lock`. Both lines with `cardio` must name the same version:

```text
    deps: [
        Dep { name: "cardio", source: .Git { url: "https://github.com/juanpalopez/cardio.git", tag: "v0.2.0" }, caps: [.Clock, .Net, .Scheduler] }
        Dep { name: "cardio.https", source: .Git { url: "https://github.com/juanpalopez/cardio.git", tag: "v0.2.0", path: "https" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler], allow_ffi: true }
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "tls", source: .Blood, caps: [.Fs] }
        Dep { name: "tls.awslc", source: .Blood, caps: [.Fs, .Random], allow_ffi: true }
    ]
    grants: [
        Grant { via: ["http", "schedule"], source: .Blood, caps: [.Clock] }
        Grant { via: ["http", "tls.io"], source: .Blood, caps: [.Fs, .Net] }
    ]
```

It is this long because Blood wants a project to agree to what its packages may do. The HTTP client and the encryption are Blood's own, and the encryption uses AWS-LC, Amazon's library in C. That is what `allow_ffi` agrees to. If your `package.blood` lists `caps`, it must include all of the ones above.

## Ask

```blood
/// Takes an answer as a whole.
async fn ask(url: str) -> str needs { cardio.https.Web } {
    match await cardio.https.send(http.ClientRequest.get(url)) {
        .Ok(r) => "$url: status ${r.status}, ${r.body.len()} bytes"
        .Err(e) => "$url: $e"
    }
}

/// Asks all of them at the same time.
async fn ask_all(urls: Vec<str>) needs { cardio.https.Web, std.sys.Stdio } fails { cardio.Cancelled, std.sys.IoError } {
    let all: Vec<cardio.Task<Ask>> = []
    for url in urls { all.push(cx.spawn(ask(url.clone()))) }
    for t in all {
        let line = await t?
        std.sys.Stdio.write_out("$line\n")?
    }
}
```

The requests and answers are those of Blood's package `http`, so `blood map 'http.Client*' --docs` lists all they can do. Some of it:

| Write | What you get |
|---|---|
| `http.ClientRequest.get(url)`, `.post(url)` and so on | A request |
| `req.with_bearer(token)?`, `req.with_header(name, value)?` | The same request with a header |
| `req.with_json_body(text)`, `req.with_text_body(text)` | The same request with a body |
| `r.status`, `r.header(name)`, `r.text()?` | What the answer says |

## Turn it on

`main` provides the client once, for all tasks. This is the rest of `https/example`:

```blood
pub fn main() needs { std.sys.Threads, std.sys.Dns, std.sys.TlsRoots, std.sys.Net, std.sys.Poll, std.sys.Clock, std.sys.Random, std.sys.Env, std.sys.Stdio } fails { http.ClientError, cardio.Cancelled, cardio.Stuck, std.sys.IoError } {
    let urls = std.os.args()
    provide { tls.awslc.Sys, cardio.https.Live } { cardio.run(both(urls))? }
}
```

`cardio.https.Live` runs the client on one more thread, whatever the number of requests. It keeps connections for the next request to the same server. `tls.awslc.Sys` is the encryption, and Blood lets only a program's `main` or a test choose that. So this needs a plain `fn main`: an `async fn main` has no place for the `provide`.

For other settings, or servers with certificates of your own, use `cardio.https.Custom(config, roots)` instead of `Live`.

## Take an answer in pieces

Some answers are long, or come slowly, such as the text of an AI model. `open` waits only until the answer begins, and `next` for each piece:

```blood
/// Prints an answer while it comes in.
async fn show(url: str) needs { cardio.https.Web, std.sys.Stdio } fails { http.ClientError, std.sys.IoError } {
    let req: http.ClientRequest = http.ClientRequest.get(url).with_timeout(http.ClientTimeout.streaming())
    let a: cardio.https.Answer = await cardio.https.open(move req)?
    defer a.close(mut cx)
    loop {
        let piece: Option<Vec<u8>> = await cardio.https.next(a)?
        let data: Vec<u8> = piece ?? break
        std.sys.Stdio.write_out(data)?
    }
}
```

- **A piece is what came at once**, at most 16 KB. It may stop in the middle of a line or a character. For a stream of events, give the pieces to Blood's `http.SseParser`.
- **A slow task doesn't fill the memory.** The client reads four pieces ahead and then stops, so the server has to wait.
- **Giving up the wait for a piece loses nothing.** After a `timeout` around `next`, the next call gets that piece.
- **Closing an answer early closes its connection.**

## What to expect

- **A status such as 404 is an answer, not a failure.** Failures are `http.ClientError`: no connection, a wrong certificate, a time limit.
- **Requests have time limits**: 10 seconds to connect, 30 until the answer begins, 30 of silence, and a minute in all. Change them with `with_timeout(http.ClientTimeout { .. })`. `http.ClientTimeout.streaming()` has no limit in all.
- **`send` takes answers up to a size limit**, which `with_max_response_bytes` changes. `open` has none.
- **Giving up a `send` or an `open` gives up the request.** The server may have seen it.
- **Only HTTPS to public addresses works with `Live`.** To reach a server on your own machine without encryption, for a test, use `Custom` with `allow_http` and `allow_private_ips`.
- **Redirects are not followed**, proxies are not supported, and servers must know TLS 1.3.
- **AWS-LC is C code that Blood trusts.** Blood can't check or confine it, as it does with Blood code.
