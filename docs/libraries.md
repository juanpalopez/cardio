---
title: Cardio in a library
description: "Let a library, such as a web framework, run tasks that its users write."
order: 64
---

# Cardio in a library

A web framework, a job queue or a database pool can run on Cardio and have its users write tasks too. It can't list those tasks, so it takes their type as a parameter. This library runs a list of its user's tasks on all CPUs and adds up the results (`examples/steps/batch.blood`).

## The user's tasks go inside yours

```blood
/// The library's tasks. `H` is the user's task type, which the library knows nothing about.
pub enum Task<H> {
    Start { all: Vec<H> }
    Add { waits: Vec<cardio.Join>, sum: u64 }
    Theirs { h: H }
}
```

The library's `step` calls the user's for that case:

```blood
        // The user's step, inside the library's.
        .Theirs { h } => match move step(move h, mut cx) {
            .Wait(h) => .Wait(.Theirs { h: move h })
            .Done(n) => .Done(n)
        }
```

The user's `step` may answer something else than your tasks do. A web framework's handlers could end in a response while its own tasks end in `()`.

## Start the workers yourself

If the library runs on several CPUs, use `cardio.team` where a program would use `run_on`. Blood lets a `fork` call a function that the library got as an argument, but refuses a closure around it that is handed on to `run_on` (`worker_violation`).

```blood
/// Runs `all`, each task on the next CPU. `step` and `cancel` are the user's.
pub fn run_all<H: std.Storable + std.Portable + ?Discard>(
    move all: Vec<H>,
    step: (move H, mut cardio.Cx<Task<H>, u64>) -> cardio.Step<H, u64> from {},
    cancel: (move H, mut cardio.Cx<Task<H>, u64>) -> (),
) -> u64 needs { std.sys.Poll, std.sys.Clock, std.tasks.Tasks } fails { std.sys.IoError, cardio.Cancelled, cardio.Stuck } {
    let team = cardio.team<Task<H>, u64>(std.tasks.Tasks.width(), Task<H>.Start { all: move all })
    scope {
        let threads = Vec.new_linear<std.tasks.Task<(), std.tasks.NoError>>()
        for i in 0..team.count() {
            threads.push_linear(fork {
                team.work(i, { move t, mut cx => task_step(move t, mut cx, step) }, { move t, mut cx => task_cancel(move t, mut cx, cancel) })
            })
        }
        for t in move threads { t.join_ok() }
    }
    team.end()?
}
```

- `cardio.team(workers, first)` counts the workers as `run_on` does. `team.count()` tells how many there are.
- Call `team.work(i, step, cancel)` once for every `i` below that, each in its own `fork`. In a plain loop the first call would wait for ever for the others.
- When all have returned, `team.end()?` gives the result of the first task, or fails as `run_on` does.

`cardio.run`, on one thread, takes such closures as it is.

## What the user writes

`async fn`s, and an `async enum` that makes one type of them. This program uses the library (`examples/steps/prices.ablood`):

```blood
/// What the tasks share. `db.share()` makes one more handle.
struct Db { prices: Vec<u64> }

async fn price(id: u64, db: std.sync.Shared<Db>) -> u64 needs { std.sys.Clock } {
    defer db.release()
    await cardio.sleep(std.time.millis(50))
    db.with({ d => d.prices[id] })
}
async fn delivery() -> u64 needs { std.sys.Clock } {
    await cardio.sleep(std.time.millis(20))
    5
}

/// One type for both, which the library takes as its `H`.
pub async enum Ask {
    price
    delivery
}
```

`price_ask(price(..))` makes an `Ask` of a call of `price`, and `ask_step` and `ask_cancel` are what the library wants:

```blood
fn total(db: std.sync.Shared<Db>) -> u64 needs { std.sys.Poll, std.sys.Clock, std.tasks.Tasks } fails { std.sys.IoError, cardio.Cancelled, cardio.Stuck } {
    let asks = Vec.new_linear<Ask>()
    for id in 0..3 { asks.push_linear(price_ask(price(id, db.share()))) }
    asks.push_linear(delivery_ask(delivery()))
    batch.run_all(move asks, { move a, mut cx => ask_step(move a, mut cx) }, { move a, mut cx => ask_cancel(move a, mut cx) })?
}

pub fn main() needs { std.sys.Poll, std.sys.Clock, std.sys.Stdio } fails { std.sys.IoError, cardio.Cancelled, cardio.Stuck } {
    let db = std.sync.Shared.new<Db>(Db { prices: [3, 4, 5] })
    defer db.release()
    provide { std.tasks.PoolTasks } { std.sys.Stdio.write_out("${total(db)?}\n")? }
}
```

A task can't keep a borrowed value while it waits. So data that many tasks use goes in as a `std.sync.Shared`: `db.share()` makes a handle for each task, and `defer db.release()` gives it back.

A task that starts others needs the library's type, `cardio.Cx<Task<H>, u64>` here, because what it starts must be one of those tasks.

## Good to know

- **A `linear enum` can only be built in its own namespace.** If your users should start one of your tasks, give them a function that returns it.
- **Sockets can come from elsewhere.** `cardio.listen_on` takes a listening socket that the user opened, and `c.with_fd` lets you look at the socket of a connection. See [Network](network.md#connections).
- **Blocking code in a user's task holds up its worker.** Ask for [`cardio.blocking`](blocking.md) there.

## With step functions

A user without the translator writes the step function. It works in any library if it is generic over the loop's types. Give `S` and `R` these bounds, or Blood refuses waits such as `timeout` inside it:

```blood
/// Its tasks, which only wait a little.
pub linear struct Ask { priv id: u64, priv nap: cardio.Sleep }

fn ask_step<S: std.Storable + ?Discard, R: std.Storable>(move a: Ask, prices: Vec<u64>, mut cx: cardio.Cx<S, R>) -> cardio.Step<Ask, u64> needs { std.sys.Clock } {
    let Ask { id, nap } = move a
    match move cardio.sleep_step(move nap, mut cx) {
        .Wait(nap) => .Wait(Ask { id, nap: move nap })
        .Done(_) => .Done(prices[id])
    }
}
```

`prices` is the program's own data. A task can't keep a borrowed value while it waits, so the closure passes it in at every step:

```blood
fn total(prices: Vec<u64>) -> u64 needs { std.sys.Poll, std.sys.Clock, std.tasks.Tasks } fails { std.sys.IoError, cardio.Cancelled, cardio.Stuck } {
    let asks = Vec.new_linear<Ask>()
    for id in 0..prices.len() { asks.push_linear(Ask { id, nap: cardio.sleep(std.time.millis(50)) }) }
    run_all(
        move asks,
        { move a, mut cx => ask_step(move a, prices, mut cx) },
        { move a, mut cx => { let Ask { nap, .. } = move a; cardio.sleep_cancel(move nap, mut cx) } },
    )?
}
```

Next: [Step functions](steps.md)
