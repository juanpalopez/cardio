# cardio

![Cardio: an async runtime for Blood. 100,000 tasks on one thread.](assets/banner.png)

[![BloodPulse: juanpalopez/cardio](https://bloodpulse.dev/api/badge/juanpalopez/cardio.svg)](https://bloodpulse.dev/p/juanpalopez/cardio)

An async runtime for [Blood](https://github.com/anomalyco/blood): what Tokio does for Rust, written in plain Blood. One thread runs many thousands of waiting tasks, and a program can use all CPUs. In `examples/timers`, 100,000 tasks sleep at once on one thread with 22 MB.

Early days: tasks, joins, timers, cancellation, TCP, channels, blocking work on other threads, several CPUs and waiting for several things at once work, and so do HTTPS requests with the separate package [`cardio.https`](docs/https.md). Works with Blood 0.0.25 to 0.0.29.

## Install

Add the library to your Blood package:

```sh
blood pkg add github:juanpalopez/cardio@v0.2.0 --caps Clock,Net,Scheduler
```

It comes with a translator that gives Blood `async` and `await`. Nothing has to be installed for it: copy one small file, `async.blood`, into your package and commit it:

```sh
install -m 644 "$(blood pkg info cardio | sed -n 's/^ *cached: //p')/async.blood" .
```

## Write tasks with `await`

Put this in `main.ablood`. If your package has a `main.blood` from `blood new`, delete it, because the translator writes that file:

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
blood run async.blood -- run greet.main
```

It prints `hello, blood, hello, cardio`. [The translator](docs/await.md) turns the file into plain Blood, `main.blood`, and then calls `blood run`. See [how it works](docs/translation.md).

Both tasks sleep at the same time, on one thread. The same style gives you [TCP servers and clients](docs/network.md), [HTTPS requests](docs/https.md), [channels](docs/channels.md), [time limits and choices](docs/waiting.md), [work on other threads](docs/blocking.md) and [all CPUs](docs/workers.md).

**Prefer no translator?** Then write what it would: a `step` function that moves each task from one wait to the next. That is plain Blood, needs nothing but the library, and works with everything here. See [Step functions](docs/steps.md).

## Documentation

Read it at [cardio.bloodpkgs.org](https://cardio.bloodpkgs.org/), with a page for every type and function and a search, or here:

| Page | Covers |
|---|---|
| [Getting started](docs/start.md) | Adding Cardio, and the program above piece by piece |
| [`await`](docs/await.md) | Writing tasks as `async fn`s: starting, awaiting and running them |
| [How the translator works](docs/translation.md) | What becomes of an `async fn`, and what `async.blood` does |
| [Tasks](docs/tasks.md) | Starting, awaiting, cancelling and waking tasks |
| [Waiting](docs/waiting.md) | Timers, `timeout`, `any`, `all`, and operations of your own |
| [Network](docs/network.md) | TCP servers and clients |
| [HTTPS](docs/https.md) | HTTPS requests that tasks wait for |
| [Channels](docs/channels.md) | Passing values between tasks, and to and from other threads |
| [Blocking work](docs/blocking.md) | Reading files and other work that would hold up all tasks |
| [Several CPUs](docs/workers.md) | Workers, spreading tasks and connections over them |
| [Cardio in a library](docs/libraries.md) | Libraries, such as web frameworks, whose users write tasks |
| [Step functions](docs/steps.md) | Writing tasks without the translator |
| [Testing](docs/testing.md) | Tests in which sleeping takes no time |
| [Coming from Tokio](docs/tokio.md) | What each Tokio call becomes, and what behaves differently |
| [What's new](docs/changes.md) | What each version added, and how to update |

In a project that uses Cardio, `blood map 'cardio.*' --docs` lists every function and type, and `blood show --sig --docs cardio.run` explains one. The pages above come with the package too, so both match the version you use.

## Examples

    blood run --release timers.main -- 100000
    blood run --release fastest.main -- 100000
    blood run --release echo.main -- 7979
    blood run --release awaiting.main -- 7979
    blood run greet.main
    blood run guide.main
    blood run --release cpus.main

`timers` starts tasks that sleep twice and adds up their results. `fastest` asks two servers per task, takes the first answer and gives up after 300 ms. `echo` is a TCP server on all CPUs that sends back what it gets, and `awaiting` is a smaller one on one CPU. `greet` is the program above, and `guide` and `cpus` are the programs of the pages. All are written with `await`: read the `.ablood` files. `examples/steps` has programs with step functions, such as the same echo server: `blood run --release echo_steps.main -- 7979`.

## Working on Cardio

The site is made from this README, `docs/` and the `///` comments by [blud](https://github.com/ryuzcorp/blud) (Linux only). `sh docs/build.sh` writes it to `site/`, and `blud.toml` has its options. A new page in `docs/` needs a `title`, a `description` and an `order` at its top. A merge to `main` publishes the site.

The `await` translator is in `await/`. After a change to the translator or to an `.ablood` file, run `await/update.sh`. That also joins its files into the script `await.blood`, which the `async.blood` of a project runs. `cardio-await` in the top folder is the command that users can install instead. `await/install_test.sh` tries both in a new package. When Cardio gets a new function or wait, add its header to `await/src/known.blood`. A test fails when either is forgotten.

`https/` is a package of its own, `cardio.https`, so that Cardio itself depends on nothing. It isn't in the workspace, because it needs more rights than Cardio has. `sh https/test.sh` checks, tests and lints it with the Cardio beside it, on the Blood that `workspace.blood` names; it doesn't work on the oldest one.

`blood test` runs all other tests. The programs in the docs live in `examples/`: those with step functions in `steps`, those with `await` in the other folders; change a page and its program together, or a test fails.

To release a version, change `version` in `package.blood` and in the docs' `blood pkg add` lines, and each `tag` in `https/package.blood`, `https/example/package.blood` and `docs/https.md` (a test compares them), merge, and tag that commit on `main`: `git tag v0.2.0 && git push origin v0.2.0`. Never move a tag that is out: `package.lock` files point at its commit.
