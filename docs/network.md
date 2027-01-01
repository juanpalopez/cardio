---
title: Network
description: "TCP servers and clients: listen, accept, connect, read and write."
order: 40
---

# Network

Cardio has TCP: servers, clients, reading and writing. Each socket is watched by the worker that opened it, which in a plain `run` is the only one.

## Connections

| Write | What you get |
|---|---|
| `cardio.listen(addr, mut cx)?` | A `Listener`, at once |
| `cardio.accept(l)` | A wait for the next client's `Conn` |
| `cardio.connect(addr)` | A wait for a `Conn` to a server |
| `cardio.read(c, move buf, max)` | A wait for data. Its result `got` has the buffer, `got.buf`, with up to `max` bytes added, and their number, `got.n` |
| `cardio.write(c, move buf)` | A wait until all of `buf` is sent. It gives the buffer back empty, ready for the next use |
| `c.shutdown_write(cx)?` | Tells the peer that no more data will come. You can still read |
| `l.close(mut cx)`, `c.close(mut cx)` | Closes it |
| `c.detach(mut cx)?`, then `loose.attach(mut cx)?` | Moves a connection to [another worker](workers.md#connections) |
| `cardio.listen_on(move fd, mut cx)?`, `cardio.loose_conn(move fd)?` | Takes over a socket that was opened some other way: a `Listener`, or a connection to `attach` |
| `c.detach(mut cx)?.into_fd()` | Gives the socket away, still non-blocking |
| `c.with_fd(cx, { fd => .. })?` | Lets a function see the socket, to ask for its port for example |
| `c.can_read(mut cx)?`, `c.can_write(mut cx)?` | Whether to try now. If not, the task is woken when that changes. For code that [moves the data itself](#moving-data-yourself) |
| `c.read_blocked(mut cx)?`, `c.write_blocked(mut cx)?` | Says that the system would have had to wait |

Addresses are `std.sys.SocketAddr`: `SocketAddr.localhost(7979)`, `SocketAddr.parse("192.168.1.5:80")?`, and `SocketAddr.unspecified(80)` to listen on every IPv4 address of the machine.

`accept`, `connect`, `read` and `write` are [waits like any other](waiting.md). They can fail with `std.sys.IoError`, and need `std.sys.Net`; `accept` and `connect` also need `std.sys.Poll`.

## Moving data yourself

`read` and `write` copy the data through your program. Code that leaves it in the kernel, such as a proxy that uses `splice` on Linux, can do its own calls and let Cardio do the waiting. In a [step function](steps.md):

1. Ask `c.can_read(mut cx)?`. If it is false, answer `.Wait`: the task is woken when there is something to read.
2. Make the call on the descriptor that `c.with_fd` shows. It never waits, because the socket is non-blocking.
3. When the call says that it would have to wait (`EAGAIN`), call `c.read_blocked(mut cx)?` and go back to 1.

`c.can_write` and `c.write_blocked` do the same for writing. After a few rounds let other tasks run, with `cx.wake(cx.me())` and `.Wait`. These functions come with the version after 0.2.0.

## An echo server

It takes connections and gives each to the next CPU. This is `examples/guide/network.ablood`:

```blood
/// Takes connections and gives each to the next worker.
pub async fn serve(port: u16) needs { std.sys.Net, std.sys.Poll, std.sys.Clock } fails { std.sys.IoError } {
    let l = cardio.listen(std.sys.SocketAddr.localhost(port), mut cx)?
    defer l.close(mut cx)
    loop {
        match await cardio.accept(l) {
            .Ok(c) => match try c.detach(mut cx) {
                .Ok(loose) => cx.spawn_on(cx.next_worker(), talk(move loose))
                .Err(_) => () // it broke already
            }
            .Err(_) => await cardio.sleep(std.time.millis(100))
        }
    }
}

/// Runs on the worker that got the connection.
async fn talk(loose: cardio.LooseConn) needs { std.sys.Net, std.sys.Poll } {
    let c = loose.attach(mut cx) ?? return
    defer c.close(mut cx)
    let buf: std.bytes.Bytes = std.bytes.Bytes.new()
    loop {
        let got = await cardio.read(c, move buf, 4096) ?? return
        if got.n == 0 { return }
        buf = await cardio.write(c, move got.buf) ?? return
    }
}
```

- **`defer c.close(mut cx)`** closes the connection however the function ends, also when its task is cancelled. Blood refuses the program without it.
- **`?? return`** ends the task when the connection breaks.
- **A connection belongs to its worker**, so `detach` and `attach` move it to the next one. See [Several CPUs](workers.md#connections). On one CPU, `cx.spawn(talk(move c))` is enough: that server is `examples/await`, on the page about [`await`](await.md#a-server).

## A client

Give `connect` and `read` a time limit, or they may wait for minutes:

```blood
/// Sends one message, and waits at most five seconds for the answer.
async fn ask(port: u16, message: str) -> str needs { std.sys.Net, std.sys.Poll, std.sys.Clock } fails { std.sys.IoError, cardio.TimedOut } {
    let c = await cardio.timeout(std.time.seconds(5), cardio.connect(std.sys.SocketAddr.localhost(port)))?
    defer c.close(mut cx)
    let out: std.bytes.Bytes = std.bytes.Bytes.new()
    out.push_str(message)
    let _ = await cardio.write(c, move out)?
    let got = await cardio.timeout(std.time.seconds(5), cardio.read(c, std.bytes.Bytes.new(), 4096))?
    got.buf.to_str_range(0, got.n) ?? "not text"
}
```

## What to expect

- **`got.n` is 0 when the peer sends no more.** That is not a failure: you may still have something to write.
- **A read gives what has come, not a whole message.** Read again, into the same buffer, until your message is complete.
- **Giving up a wait keeps the connection.** After a `timeout` around a `read`, the connection still works and no data is lost, but the buffer you passed is dropped. If it held the start of a message, keep that part in a variable of its own and read into a fresh buffer. A `write` that is given up may have sent part of its data; usually the connection is of no use then.
- **Failures don't close anything**, except in `connect`, which has no connection to give you. Close the connection or listener yourself; the compiler reminds you.
- **An `accept` that fails is no reason to stop.** The listener still works. Sleep a little before the next try, as the server above does: the usual reason is too many open files.
- **`connect` can take minutes to give up** when nobody answers. Put it in a `timeout`.
- **One task at a time can wait to read from a connection, and one to write to it.** They may be different tasks: make the wait where the `Conn` is, and hand it to the other task. When the connection is closed, both waits fail.
- **A task can do 128 reads, writes and accepts in a row**, counted together with sends and receives on [channels](channels.md). Then the other tasks have their turn, so a busy connection doesn't hold up the others.
- **Close connections before `run` ends.** A `defer` does this for tasks that are left. A `Conn` carried out of the run in some other way can't be used or closed any more.

## Not there yet

Host names (`std.sys.Dns` can look them up, but blocks, so do it as [blocking work](blocking.md)), the address of a client that connected, UDP, Unix sockets, and TLS on a `Conn`. To send HTTPS requests, use [`cardio.https`](https.md).

## With step functions

This is most of `examples/steps/echo.blood`, the same server with a time limit on each read. Each task is in one of these states:

```blood
/// Every kind of task in this program.
pub linear enum Job {
    /// Opens the listener.
    Start { port: u16 }
    /// Takes connections and starts a task for each.
    Accept { s: Server }
    /// Waits a little after a connection could not be taken, because too many files are open for example.
    Rest { l: cardio.Listener, nap: cardio.Sleep }
    /// Begins with a connection that another worker took.
    Greet { c: cardio.LooseConn }
    /// Waits for data.
    Read { c: cardio.Conn, w: cardio.Timeout<cardio.Read> }
    /// Sends it back.
    Write { c: cardio.Conn, w: cardio.Write }
}
pub linear struct Server { priv l: cardio.Listener, priv w: cardio.Accept }
```

A wait doesn't take the connection, it only names it, so a state holds both. Small helpers put them together:

```blood
fn reading(move c: cardio.Conn, move buf: std.bytes.Bytes) -> Job {
    let w = cardio.timeout(std.time.seconds(60), cardio.read(c, move buf, 4096))
    .Read { c: move c, w: move w }
}
```

The step function goes on from state to state until it must wait:

```blood
            .Read { c, w } => {
                let got: Option<cardio.Step<cardio.Timeout<cardio.Read>, cardio.Got>> = try cardio.timeout_step(move w, mut cx, cardio.read_step<Job, bool>, cardio.read_cancel<Job, bool>)
                match move got {
                    .Some(.Wait(w)) => { return .Wait(.Read { c: move c, w: move w }) }
                    .Some(.Done(got)) => {
                        if got.n == 0 { c.close(mut cx); return .Done(true) } // the client sends no more
                        now = writing(move c, move got.buf)
                    }
                    // It was silent for too long, or the connection broke.
                    .None => { c.close(mut cx); return .Done(true) }
                }
            }
            .Write { c, w } => match try cardio.write_step(move w, mut cx) {
                .Ok(.Wait(w)) => { return .Wait(.Write { c: move c, w: move w }) }
                .Ok(.Done(buf)) => { now = reading(move c, move buf) }
                .Err(_) => { c.close(mut cx); return .Done(true) }
            }
```

And `cancel` gives back the wait, then the connection:

```blood
        .Read { c, w } => { cardio.timeout_cancel(move w, mut cx, cardio.read_cancel<Job, bool>); c.close(mut cx) }
        .Write { c, w } => { cardio.write_cancel(move w, mut cx); c.close(mut cx) }
```

The example uses all CPUs: `Accept` gives each new connection to the next worker, as [Several CPUs](workers.md#connections) shows.

Don't put a plain value beside a read or write in a task state. With `Write { c: cardio.Conn, w: cardio.Write, done: bool }`, Blood copies the whole buffer: three times for each message in an echo server, and still once since Blood 0.0.29. Nothing breaks, but it is slower. Put everything in one struct, as `Server` above, and give the state only that: `Write { s: Sending }`, with `linear struct Sending { c: cardio.Conn, w: cardio.Write, done: bool }`.

Next: [Channels](channels.md)
