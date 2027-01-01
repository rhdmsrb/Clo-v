# CLO-V

An iPhone app for deciding what to wear. You post 2 or 4 outfit photos, and other people vote on the one they like best before the timer runs out.

I'm building it in SwiftUI with a Supabase backend. It's in beta on TestFlight.

![Two CLO-V screens: the feed asking which of two looks feels more effortless, and the welcome screen](docs/clo-v.jpg)

## What it does

**Voting.** Each post is called a Fit-Check. You swipe between the photos and press and hold the one you want to vote for. You can change your mind while voting is open, comment on a specific photo, and say why you picked it.

**Audience.** A Fit-Check can go to everyone, to friends, to one group, or only to yourself.

**Groups and friends.** Groups are private and joined with an invite code. You can follow people, add friends, and see who you have in common.

**Explore.** Search covers people, tags and looks, with trending tags and popular posts when you haven't typed anything.

**Wardrobe.** You can save your clothes, plan outfits, and see how often you wear each piece. The planner can suggest an outfit from your own wardrobe for today's weather.

**Insights.** Your profile shows how your looks did over 7 days, 30 days or all time.

## How it's built

| Part | Tools |
| --- | --- |
| App | SwiftUI, iOS 17, iPhone only |
| Backend | Supabase: Postgres, Auth, Storage, Edge Functions |
| Sign-in | Email, Apple, Google |
| Project file | XcodeGen, from `project.yml` |

Some of the decisions behind it:

- **Access rules live in the database.** Who can see a post, blocks between users and group membership are enforced with Postgres row-level security, so a modified client can't get around them. One shared function decides who can see a Fit-Check, and photos, votes and comments follow it.
- **Posting happens in two steps.** The app creates a draft, uploads the photos, then publishes. If an upload fails, a retry continues from where it stopped.
- **Hold-to-vote has an accessible path.** VoiceOver, Dynamic Type and Reduce Motion are supported throughout the app.
- **Vote logic is separate from the screens.** It takes its network calls as a parameter, so the tests can run it with fakes.

There are about 440 unit tests and 60 UI tests, plus SQL tests for the access rules and rollback scripts for the newer migrations.

## Run it

You need a Mac with Xcode. The sample mode uses built-in data, so you don't need an account.

```sh
git clone https://github.com/rhdmsrb/Clo-v.git
cd Clo-v
xcrun simctl list devices booted
scripts/run-simulator.sh <simulator-id> --sample
```

Open a simulator first, and use its ID from the list. After adding or removing source files, run `xcodegen generate` instead of editing the Xcode project by hand.

## Layout

```
CLOV/Sources/
  App/          app state, push notifications, sample data
  Components/   shared views and theme
  Models/       logic without UI, mostly unit tested
  Networking/   Supabase calls, one file per area
  Screens/      one folder per screen
CLOVTests/      unit tests
CLOVUITests/    UI tests
supabase/       migrations, rollbacks, SQL tests, Edge Functions
```
