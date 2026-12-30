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

Addresses are `std.sys.SocketAddr`: `SocketAddr.localhost(7979)`, `SocketAddr.parse("192.168.1.5:80")?`, and `SocketAddr.unspecified(80)` to listen on every IPv4 address of the machine.

`accept`, `connect`, `read` and `write` are [waits like any other](waiting.md), with a `_step` and a `_cancel` function. Their steps can fail with `std.sys.IoError`, and need `std.sys.Net`; `accept_step` and `connect_step` also need `std.sys.Poll`.

## An echo server

This is most of `examples/echo`. Each task is in one of these states:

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

## What to expect

- **`got.n` is 0 when the peer sends no more.** That is not a failure: you may still have something to write.
- **A read gives what has come, not a whole message.** Read again, into the same buffer, until your message is complete.
- **Giving up a wait keeps the connection.** After a `timeout` around a `read`, the connection still works and no data is lost, but the buffer you passed is dropped. If it held the start of a message, keep that part in your state and read into a fresh buffer. A `write` that is given up may have sent part of its data; usually the connection is of no use then.
- **Failures don't close anything**, except in `connect`, which has no connection to give you. Close the connection or listener yourself; the compiler reminds you.
- **An `accept` that fails is no reason to stop.** The listener still works. Sleep a little before the next try, as the example does: the usual reason is too many open files.
- **`connect` can take minutes to give up** when nobody answers. Put it in a `timeout`.
- **One task at a time can wait to read from a connection, and one to write to it.** They may be different tasks: make the wait where the `Conn` is, and hand it to the other task. When the connection is closed, both waits fail.
- **A step can do 128 reads, writes and accepts**, counted together with sends and receives on [channels](channels.md). After that they answer `.Wait` and the task is ready again at once, so a busy connection doesn't hold up the others.
- **Don't put a plain value beside a read or write in a task state.** With `Write { c: cardio.Conn, w: cardio.Write, done: bool }`, Blood 0.0.26 copies the whole buffer whenever the state is taken apart. Nothing breaks, but it is slower. Put everything in one struct, as `Server` above, and give the state only that: `Write { s: Sending }`, with `linear struct Sending { c: cardio.Conn, w: cardio.Write, done: bool }`.
- **Close connections before `run` ends.** The `cancel` functions do this for tasks that are left. A `Conn` carried out of the run in some other way can't be used or closed any more.

## Not there yet

Host names (`std.sys.Dns` can look them up, but blocks, so do it as [blocking work](blocking.md)), the address of a client that connected, UDP, Unix sockets and TLS.

Next: [Channels](channels.md)
