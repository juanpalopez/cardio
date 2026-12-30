# cardio

[![BloodPulse: juanpalopez/cardio](https://bloodpulse.dev/api/badge/juanpalopez/cardio.svg)](https://bloodpulse.dev/p/juanpalopez/cardio)

An async runtime for [Blood](https://github.com/anomalyco/blood): what Tokio does for Rust, written in plain Blood. One thread runs many thousands of waiting tasks, and a program can use all CPUs. In `examples/timers`, 100,000 tasks sleep at once on one thread with 14 MB.

Early days: tasks, joins, timers, cancellation, TCP, channels, blocking work on other threads, several CPUs and waiting for several things at once work. Works with Blood 0.0.25 and 0.0.26.

```sh
blood pkg add github:juanpalopez/cardio@v0.1.0 --caps Clock,Net,Scheduler
```

## Write tasks with `await`

```blood
namespace greet

async fn hello(name: str) -> str needs { std.sys.Clock } {
    await cardio.sleep(std.time.millis(50))
    "hello, $name"
}

async fn main() needs { std.sys.Stdio } fails { cardio.Cancelled, std.sys.IoError } {
    let a = cx.spawn(hello("blood"))
    let b = cx.spawn(hello("cardio"))
    std.sys.Stdio.write_out("${await a?}, ${await b?}\n")?
}
```

```sh
cardio-await run greet.main
```

Blood itself has no `async`/`await`. Cardio's translator, [`cardio-await`](docs/await.md), turns this into plain Blood and then calls `blood`.

## Or as step functions

Without the translator you write what it would. A step runs until it must wait, then returns `.Wait` with what it needs to go on. All tasks of a program are variants of one enum:

```blood
namespace app

pub enum Job {
    Greet { g: Greeting }
    Main { wait: Option<cardio.Join> }
}

linear struct Greeting { name: str, nap: cardio.Sleep }

fn step(move job: Job, mut cx: cardio.Cx<Job, str>) -> cardio.Step<Job, str> needs { std.sys.Clock } {
    match move job {
        .Greet { g } => {
            let Greeting { name, nap } = move g
            match cardio.sleep_step(move nap, mut cx) {
                .Wait(nap) => .Wait(.Greet { g: Greeting { name: move name, nap: move nap } })
                .Done(_) => .Done("hello, $name")
            }
        }
        .Main { wait } => {
            let w = match move wait {
                .Some(w) => move w
                .None => cardio.join(cx.spawn(.Greet { g: Greeting { name: "blood", nap: cardio.sleep(std.time.millis(50)) } }))
            }
            match try cardio.join_step(move w, mut cx) {
                .Ok(.Wait(w)) => .Wait(.Main { wait: .Some(move w) })
                .Ok(.Done(text)) => .Done(move text)
                .Err(_) => .Done("nobody there")
            }
        }
    }
}

fn cancel(move job: Job, mut cx: cardio.Cx<Job, str>) {
    match move job {
        .Greet { g } => { let Greeting { nap, .. } = move g; cardio.sleep_cancel(move nap, mut cx) }
        .Main { wait } => match move wait { .Some(w) => cardio.join_cancel(move w, mut cx), .None => () }
    }
}

pub fn main() needs { std.sys.Poll, std.sys.Clock, std.sys.Stdio } fails { std.sys.IoError, cardio.Cancelled, cardio.Stuck } {
    let text = cardio.run(
        Job.Main { wait: .None },
        { move j, mut cx => step(move j, mut cx) },
        { move j, mut cx => cancel(move j, mut cx) },
    )?
    std.sys.Stdio.write_out("$text\n")?
}
```

## Documentation

Read it at [juanpalopez.github.io/cardio](https://juanpalopez.github.io/cardio/), with a page for every type and function and a search, or here:

| Page | Covers |
|---|---|
| [Getting started](docs/start.md) | Adding Cardio, and the program above piece by piece |
| [`await`](docs/await.md) | Writing tasks as `async fn`s: starting, awaiting and running them |
| [Tasks](docs/tasks.md) | Starting, joining, cancelling and waking tasks, and the rules for steps |
| [Waiting](docs/waiting.md) | Timers, `timeout`, `any`, `all`, and operations of your own |
| [Network](docs/network.md) | TCP servers and clients |
| [Channels](docs/channels.md) | Passing values between tasks, and to and from other threads |
| [Blocking work](docs/blocking.md) | Reading files and other work that would hold up all tasks |
| [Several CPUs](docs/workers.md) | Workers, spreading tasks and connections over them |
| [Cardio in a library](docs/libraries.md) | Libraries, such as web frameworks, whose users write tasks |
| [Testing](docs/testing.md) | Tests in which sleeping takes no time |
| [Coming from Tokio](docs/tokio.md) | What each Tokio call becomes, and what behaves differently |

In a project that uses Cardio, `blood map 'cardio.*' --docs` lists every function and type, and `blood show --sig --docs cardio.run` explains one. The pages above come with the package too, so both match the version you use.

## Examples

    blood run --release timers.main -- 100000
    blood run --release fastest.main -- 100000
    blood run --release echo.main -- 7979
    blood run --release awaiting.main -- 7979
    blood run greet.main

`timers` starts tasks that sleep twice and adds up their results. `fastest` asks two servers per task, takes the first answer and gives up after 300 ms. `echo` is a TCP server on all CPUs that sends back what it gets, and `awaiting` is the same server on one CPU, written with `await`. `greet` is the program above.

## Working on Cardio

The site is made from this README, `docs/` and the `///` comments by [blud](https://github.com/ryuzcorp/blud) (Linux only). `blud build` writes it to `site/`, and `blud.toml` has its options. A new page in `docs/` needs a `title`, a `description` and an `order` at its top. A merge to `main` publishes the site.

The `await` translator is in `await/`. `docs/await.md` shows `examples/greet` and `examples/await`. After a change to the translator or to an `.ablood` file, run `await/update.sh`. When Cardio gets a new function or wait, add its header to `await/src/known.blood`. A test fails when either is forgotten.

`blood test` runs all tests. The programs in the docs live in `examples/docs` and `examples/echo`; change a page and its program together, or a test fails.

To release a version, change `version` in `package.blood` and in the docs' `blood pkg add` and `git clone` lines (a test compares them), merge, and tag that commit on `main`: `git tag v0.1.0 && git push origin v0.1.0`. Never move a tag that is out: `package.lock` files point at its commit.
