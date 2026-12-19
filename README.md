<p align="center"><img src="brand/icon.png" width="128" alt="Stretchy Pants icon: blue trousers with a yellow elastic waistband being pulled wide"></p>
<h1 align="center">Stretchy Pants</h1>
<p align="center"><b>Room for one more project.</b></p>

> **Status: in development.** There is no download yet, and it isn't ready to look after real work. Please don't point it at anything you'd miss.

AI coding tools make it easy to start ten projects a week. Your Mac's disk is the same size it was before. Cleaners help by deleting caches, but the caches come back, and the projects you stopped touching in spring are still there.

Stretchy Pants is a Mac menu bar app for people who don't have time for any of that. You give it a free-space limit and a drive. When your disk drops below the limit, it finds projects you've stopped using and moves them to the drive. When you want one back, you click **Bring back**.

<p align="center"><img src="brand/window.png" width="440" alt="The Stretchy Pants window. 45.28 GB is free, just under a 46 GB limit. Four projects could go to the drive: space-llama, recipe-robot, haunted-toaster and todo-app-number-9. Each shows how much it frees, when it was last touched, and Move and Keep buttons."></p>
<p align="center"><i>The app with made-up projects on a test Mac, captured on 18 December 2026. Nothing moves until you click Move, unless you tick the box at the bottom.</i></p>

## How it's meant to work

1. **It looks.** Every 15 minutes it checks your free space. If there's enough, it does nothing.
2. **It picks.** It looks for projects nobody has touched in a month, and tells you why it chose each one.
3. **It asks.** You approve each move, until you decide to let it work alone.
4. **It moves carefully.** It copies the folder, compares every file with the original, writes down what it did, and only then removes the original.
5. **It brings things back** to where they were, checked the same way.

## Where's the AI?

It's built, and it's switched off, because it hasn't earned its place yet.

The idea was a small model on your own Mac judging which projects you're finished with for now. So it got a test: 270 moments from real project histories, where what happened in the next month was already known. The model was [T-Decision-1 9B](https://huggingface.co/t-tech/T-Decision-1-9B), in a compressed version.

| | Ranking score (1 is perfect, 0.5 is a coin toss) |
|---|---|
| "How long since anyone touched it?" | 0.849 |
| The AI model | 0.860 |

That gap is too small to mean anything, and the model needs about 7 GB of memory. One plain question does the job about as well. It's one person's projects, so your results could differ. The model stays in the code as an option, and it becomes the default when one clearly wins.

If you do switch it on, it sees names, sizes and dates, never what's in your files. It answers one question, keep or move. It can't run commands, choose a destination or delete anything.

## What always stays put

These rules are ordinary code, and no answer from the model gets past them. A folder stays put if:

- something has a file open in it
- it has changes you haven't committed, or commits that exist nowhere else
- it syncs with another computer, because moving it would delete it there too
- it shares a Git repository with another folder
- it holds keys or passwords and the drive isn't encrypted
- you pinned it, or you used it or brought it back in the last two weeks
- any of those checks couldn't be completed, or its Git settings include something unfamiliar

## What it won't do

- Clean caches. Plenty of good free apps already do that, including [Moppo](https://github.com/anguria-studio/Moppo) and [Mole](https://github.com/tw93/Mole).
- Replace a backup. A moved project lives on one drive, so back that drive up.
- Send anything anywhere. There's no account and no tracking.

## Build it

You need macOS 15 or later and a current Xcode.

```sh
swift test
bash scripts/make-app.sh     # makes out/Stretchy Pants.app
```

`scripts/dummy-data.sh` fills a test virtual machine with made-up projects. It refuses to run on a real Mac. `scripts/window-check.sh` then opens the app there, clicks **Move** and **Bring back**, and checks the project comes back identical. GitHub runs it on every pull request.

## Credits

Measuring what a folder really frees is adapted from Moppo, under the MIT licence. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Made by Ian Trimble at [Remnant Security](https://remnantsecurity.com). [MIT licence](LICENSE).
