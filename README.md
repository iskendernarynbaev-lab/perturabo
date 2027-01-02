# Perturabo

An AI agent builder for macOS. Describe a task in your own words, get a ready draft of an agent, try it in chat and run it. For complex tasks, agents team up in groups and pass results to each other.

![Home](docs/screenshots/home.jpg)

> Work in progress. The screenshots show demo data.

## Features

### Creating an agent

Instead of a long form you get a draft right away: instructions, tools, schedule and limits. Guesses are marked, so you can keep or change them. Edit by hand or in words: “make the digest shorter”, “send it at 18:30”. A chat next to the draft lets you try the agent before saving.

![Agent draft](docs/screenshots/create-agent.jpg)

### Agent groups

A complex task is split into steps, and you arrange the steps into a graph with the mouse. Agents that are not linked work at the same time, the others wait for results. During a run you can see who is working, who is waiting and who is done.

![Agent group](docs/screenshots/group.jpg)

### Runs

A log of every agent run: status, duration, number of steps and cost. Open any run to see it step by step. If an action needs permission, the agent stops and asks.

![Runs](docs/screenshots/runs.jpg)

### Appearance

An interactive brain reacts to the cursor and to working agents. The accent colour of the whole interface is set in RGB and changes instantly. Languages: English and Russian.

![Settings](docs/screenshots/settings.jpg)

### And more

- Ready-made templates, and connections for Jira and Telegram.
- Agent versions: compare them and go back to an earlier one.
- A menu bar icon that shows who is running and who is waiting for you.
- Keyboard control, with support for Reduce Motion and Increase Contrast.

## Tech

- Swift, SwiftUI and AppKit
- Metal for the brain
- Swift Charts for charts
- macOS 14 or later, no third-party libraries

## Getting started

You need macOS 14 or later, Xcode and Go (`brew install go`).

```bash
git clone https://github.com/iskendernarynbaev-lab/perturabo.git
cd perturabo/Perturabo-frontend
./run.sh
```

Tests: `./test.sh`. Development notes: [Perturabo-frontend/README.md](Perturabo-frontend/README.md).
