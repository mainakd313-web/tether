# Tether's design

How the iPhone app looks and moves. The code is in `App/Views/Style.swift` (colours, type, cards, formats),
`App/Views/Motion.swift` (springs, pressing, zoom, parallax, reveals) and `App/Views/Components.swift`
(the building blocks). Use them rather than new one-off styles.

## The idea: band glow

The Galaxy Fit3's screen shows vivid colour on true black, and the app takes its look from that. Dark mode
is true black (`Palette.background`), light mode is cool paper, and every card is a pane of Liquid Glass. Colour
is light coming off the band. It's used for data and actions, and in one other place: the page's prism
field, white light split into its spectrum behind the glass (see Glass below):

- Each metric owns one colour everywhere: its icon, ring, chart, card glow and detail-screen backdrop.
  Steps `Palette.steps`, heart `heart`, sleep `sleep`, blood oxygen `oxygen`, stress `stress`, calories
  `calories`, active minutes and workouts `active`. Each has a lighter `…Glow` partner for gradients.
- Heart rate zones are the heart colour, deeper with each zone (`HeartZone.tint`), in the profile and on a
  workout's screen alike.
- Sleep stages: `sleepAwake`, `sleepREM`, `sleepLight`, `sleepDeep`.
- Actions and Tether itself use `Palette.accent`, the steps green. Set `.tint(Palette.accent)` at the root.
- Health status levels have their own colours, used only on the ring round the profile picture, its level
  and the Worth a look card: `statusGood` (the accent green) for great and good, `statusFair` amber,
  `statusLow` red, each with a `…Glow` partner.
- Small text is `.primary` or `Palette.quiet`, never a data colour. Data colours are for numbers of 20 pt and
  up, icons, rings and charts. `Palette.quiet` is the grey for labels, units, times and notes: SwiftUI's `.secondary`
  has a contrast of only 3.3 to 1 on the light cards, and small text needs 4.5.
- A small word that has to be in a colour, as on a chip or in a line about a problem, takes that colour's `.ink`: in
  light it has black in it, so it reaches 4.5 to 1. Numbers in a data colour reach 3 to 1.

## Type

- Text is the system font at the standard text styles (`.headline`, `.subheadline`, `.footnote`…), so it
  follows Dynamic Type. No fixed sizes, except through `.numberFont(size:)`, which scales.
- Numbers are SF Pro Rounded: `Font.heroNumber` (a screen's main number), `.cardNumber` (a card's),
  `.rowNumber` (a row of metrics), `.unit` beside them, and `.numberFont(size: 56)` for a detail
  screen's hero. Numbers that change use `ValueText` or `RollingNumber`, so the digits roll.
- Sentence case everywhere. No all-caps labels, no exclamation marks.

## Layout

- A screen is a `ScrollView` with a `LazyVStack(spacing: Spacing.cards)`, padded by `Spacing.page` at the
  sides, on `.screenBackground()`. Build screens from cards rather than Forms and Lists: a list row
  can't be a glass pane of its own.
- Content sits in `Card(tint:)`, a glass pane. A tint gives the card a faint glow of that colour from its
  top corner; give it the card's metric colour. Cards add no shadows of their own; the glass has its own.
- A card starts with `CardTitle(title:systemName:tint:opens:)`; `opens: true` adds the chevron when the
  card opens a screen.
- Two-up tiles use `LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())],
  spacing: 14)`, or rows of two with `.fixedSize(horizontal: false, vertical: true)` when both tiles in a row
  should end level (Today's readings). At accessibility text sizes they stack.
- A group of tiles that needs a name gets a `HealthSectionHeader` above it, on the page: a `.title3`
  semibold title and one line under it. Single cards don't need one; their `CardTitle` names them.
- The Health tab opens with its biggest card: the profile picture inside the health status ring
  (`HealthRingAvatar`), the score and level, one line, then the parts behind the score. Nothing else on the
  tab repeats those numbers. The profile it opens has the last 30 days of the score under the ring, a bar a
  day in its level's colour.
- Workouts: the Health tab's Workouts card lists the latest three and opens the rest, by month. A workout's
  screen has the time moving as its hero, then the summary, the heart rate against the time moving, the time
  in each zone (from the highest down) and the splits, a bar each that is longest for the fastest.
- Weekly report: the Health tab's week card (this week, last week on a week's first day, or the newest week
  with data when that one has none) shows steps, sleep and resting heart rate a row each, how each compares,
  then the best day and the step streak. The report's screen moves between weeks with `HealthDaySwitcher`,
  back to the oldest week with data and through the weeks without any; its charts set each day beside the
  same day the week before, in grey. While no day of the week with steps is over, the number on top is the
  steps so far. Nothing said of a past week speaks of now: no "yet", no "this week" (the words are in
  `WeekReport`).
- The report for a doctor shows its PDF before it's shared. It is made again when a sync or a new day changes
  its numbers, and stays as it is otherwise. Its notes say how resting heart rate and nights are counted. When
  bedtimes or wake-ups are irregular it gives the range most nights fell in, not the middle time.
- Sleep habits: the Health tab's card gives the usual bedtime and wake-up with how steady they are, the
  sleep owed over the last 7 days and the naps. Its screen draws each night of the last two weeks as a bar
  from falling asleep to waking, with the usual times as dashed lines.
- Today is only today: the activity card, then heart rate and sleep, then blood oxygen and stress, all four
  always there. Without a reading a card says how to take one; a reading or a night over two days old is grey, its
  level too, with its date and how to get a new one. A reading's own screen greys it the same way. The week belongs
  to the Health tab's weekly report.
- Today syncs by pulling it down, so its words say "Pull down", never "Tap Sync now" (`HealthRules.pullDown`). Only the
  card shown before the first data has a button for it: "Sync now", or "Try again" while the band isn't connected.
  Above the button stands what the connection needs or how the last sync ended.
- The Band tab keeps what's used day to day: the band, Sync now and Find band, Notifications, Weather,
  Music, keeping Tether running and Version, with Permissions while one isn't allowed. The rest (connection
  help, the log, the permissions once all are allowed, backups, Apple Health, deleting health data, forgetting
  the band) is in Help and data. The Backup and Apple Health rows turn amber and say so when the last backup
  or copy didn't work, or when copying has stopped. There's no clock button: Tether sets the band's clock on
  every connection and whenever the iPhone's time, time zone or region changes.
- The Notifications card says what is proven, and no more. A test that came back proves the shortcut ("Shortcut
  works"); "Working" is for one the band also showed, or for a test that passed earlier. A test that didn't come
  back stays "Not working", after a restart too, until one passes or another app's notification reaches the band.
  Texts have a shortcut of their own and prove nothing about it.
- A message waits 10 minutes for the band. The card says so while it waits, and says when it wasn't shown.
- A button always answers: Try again and Sync now show what Tether is doing or say what's missing ("Turn on
  Bluetooth first."), also when iOS is trying already.
- The Weather row shows the weather of this hour. When the forecast is over an hour old, or a new one couldn't be
  fetched, it also says what time the forecast is from and why there's nothing newer. The band gets the same: this
  hour's values, dated with the time they were measured.
- The Music row is a button only while a tap does something (allowing Apple Music, or opening Settings). When a
  button on the band did nothing, the row says why for 10 minutes at most, and not once music starts or stops
  after all or another press works.
- Daily goals are the same in Profile and on the band: the last change of each goal counts, wherever it was made.
  A newly chosen band, or the same one after a reset, gets Profile's goals; the ones it comes with don't
  replace them.
- Reminders are few, and each says what to do: a day before this install stops opening (moved to 19:00
  when that falls before 9:00 or after 21:00; a tap opens Version, which has the button), when its 7 days
  are over, every six days after that, and once an evening (18:00 to 23:00) when the band's battery is at
  20% or less and it isn't charging. The first comes once for each end. Charging takes the battery reminder
  back, and so does a battery that has charged. When copying to Apple Health is on and a new install can't go
  on with it, one notification for that install says so, and a tap opens its page. An install that can, or
  Stop copying, takes it back.
- Installing an update stays the way the owner knows it: the button in Version and on Today opens siboot in a-Shell
  mini with Tether's link copied, and the person pastes it into Custom .ipa. Builds 50 and 53 had one button that did
  all of it instead, and the owner asked for the old way back. Only Turn on Apple Health has Tether's helper
  (`tools/siboot`) do the install, because Apple Health's permission needs HealthKit turned on before Tether is signed.
- Until when an install opens stands in the profile inside the app. siboot's Refresh gives the iPhone a new
  profile and leaves the app as it is, so Tether can't see that end. Its own helper tells it
  (`tether-fit3://siboot?done=<Unix seconds>`); any app can open that address, so only a moment in the next
  8 days counts. After a Refresh made in siboot itself, Tether starts though its end has passed: Version
  says so, and the reminders every six days leave a day to renew it again.
- Backups are one JSON file a day ("Tether backup YYYY-MM-DD.json") in a folder the person picks, the newest
  7 kept. The day's file is written again once a night or a workout has come in, at most once an hour, because
  the band hands each over only once and the first of the day is made before the night. While there's nothing
  to back up, nothing is written. Before the first backup in a folder, and the first after the health data here
  began from nothing, the newest daily one there is copied to "… <date and time> earlier.json", with any others
  it takes to bring back every day, night and workout; if that fails, nothing is written. A daily one beyond the
  newest 7 is opened before it goes: when it has something the new one lacks (the iPhone was put back to an
  earlier state, or build 41 or an older one was installed again), what brings that back is copied the same way
  first, and one that can't be read stays. Those files, and any other in the folder, are never replaced or
  removed. The Restore card names the one with the most data this iPhone lacks, until it's restored.
- Restoring checks the whole file first (size, kind, version, how many entries, every time, day, number and
  text, and a profile that can be read) and makes the picture again from its pixels. The limits let through
  whatever the health data takes from the band. What is dated more than a day after the backup was made is left
  out: builds 34 to 41 wrote that while a clock was ahead. With daily backups on, what was on the iPhone is saved
  first, in a file of its own: "… <date and time> before restoring.json". Restoring
  adds to what's on the iPhone: the nights and workouts here stay, because the band hands each over only once.
  The profile, goals and picture are replaced. The question before it counts only what the iPhone still keeps
  (400 days), and says so when the nights are too old for anything but the weekly reports.
- Copying to Apple Health only adds and corrects. What Tether wrote is taken out again only when the band
  corrected the times of that sleep, never because Tether has forgotten it: after 30 days, after Delete health
  data or with a new install. Steps, distance and calories go in ten minutes at a time, a heart rate over the
  ten minutes it was measured in, a night or a nap in the parts the band recorded with the time between them
  as awake, and a workout with its pauses, so it counts the time moving there too. A copy reaches back up to
  30 days (28 for sleep), also for what the band sends late. The page names what's switched off in the Health
  app and the workouts Apple Health didn't take.
- Corners: `Radius.card` (26) for cards, `Radius.inner` (16) for blocks inside a card.
- Hierarchy beats sameness: the most important card on a screen is the biggest, with the biggest number.
  Not every card needs the same height or layout.

## Glass

Every surface is real Liquid Glass (`.glassEffect`), not a blur:

- Cards, rows and tiles that sit on the page use `Card` or `CardBackground`, which are `.regular`
  glass in the card's shape.
- Blocks inside a card (a band to connect, a chip, a bar's track) use `Palette.surfaceRaised`, a
  translucent fill, so the glass shows through. Grid lines use the translucent `Palette.hairline`.
- Glass doesn't go on glass, except for controls: `StatusCapsule`, toolbar buttons, the main button of a
  screen (`.buttonStyle(.glassProminent)` with `.controlSize(.large)`) and secondary buttons
  (`.buttonStyle(.glass)`).
- Don't wrap cards in a `GlassEffectContainer`: glass inside one container melts together, and a card
  would swallow the buttons on it.
- All the prism light comes from one white lamp beyond the screen's top-left corner (`PrismLight`), so the
  page and every card agree, as they would under one real lamp. Don't add a second light.
- Every screen sits on `.screenBackground()`, the prism field (`PrismField`): the page colour crossed by one
  ordered fan of the lamp's spectrum, red (bent least) to violet (bent most), running diagonally through the
  middle of the screen and fading as it travels. In dark mode the lamp's own glow lifts the top-left corner.
  It stays in place while the cards scroll over it, so the glass bends the colour as it moves. Dark mode adds
  the light (`.plusLighter`); light mode lays it on paper at lower strength. A health screen turns it down
  (`.screenBackground(strength: 0.6)`) so its metric colour leads.
- Each card's edge catches the lamp (`PrismRim`, drawn by `CardBackground`): a stretch of the edge about
  130 pt long lights up, white at its heart in dark mode and fringed with the spectrum either side, and the
  edge is clear the rest of the way round. The glint travels with the scroll along the side facing the lamp
  (`PrismLight.glintPoint`): on the top edge towards the right while the card is low on the screen, then
  leftwards, round the top-left corner and down the left side as the card rises, and back as the page
  scrolls back. Its place comes from the card's position in the scroll view at each frame (`visualEffect`).
  Tipping the phone also slides it along that path (`TiltSource`, Core Motion, no permission needed): tip
  the top towards you and it moves on, as when the card rises; held still at any angle it settles back in
  about two seconds, so it rests where the scroll puts it. Tilt runs only while a card is on screen and
  Tether is in front. Nothing is drawn inside the cards.
- Under Reduce Motion the glint rests in the top-left corner and tilt is off; Low Power Mode turns tilt off
  too. Under Reduce Transparency the glass turns solid
  by itself, the prism field becomes the plain page, and the glints go.

## Motion

Motion answers what the person does and shows what changed. Every helper already handles Reduce Motion,
so use them rather than raw `.animation(.spring…)`:

- Springs: `Motion.snappy` (taps, toggles), `Motion.smooth` (things moving into place), `Motion.bouncy`
  (rings filling, badges arriving). `withMotion { … }` instead of `withAnimation`.
- Cards that open something use `.buttonStyle(.pressable)`: the card sinks and tips back with a light
  haptic tap.
- A card that opens a screen grows into it: `.zoomSource(id, in: namespace)` on the card and
  `.zoomDestination(id, in: namespace)` on the screen. Swiping down folds the screen back into its card.
- One entrance per screen: the first screenful of cards uses `.appearReveal(index)`, one stagger step
  apart. Cards further down use `.scrollReveal()`. Never both on one view.
- A detail screen's header: `AmbientBackground` behind it with `.stretchy()`, and the hero number with
  `.parallax(0.3)`; put `.tracksScrollOffset()` on the ScrollView.
- `ProgressRing` sweeps in, `RollingNumber` counts up, `LiveHeart` beats at the real heart rate,
  `StatusDot` ripples while connecting. Nothing else loops, and these pause off screen and in Low Power
  Mode. No blur effects.
- Use `.sensoryFeedback` for haptics on state changes, `Haptics` from plain code.

## Charts

Swift Charts, in the metric's colour:

- Bars have rounded tops (`.cornerRadius(5)`) and a `LinearGradient` from the metric's `…Glow` colour at
  the top to its main colour. The current bar (today, this hour) is full strength and the others at 0.55.
- Detail charts have `.caption` axis labels and hairline grid lines (`Palette.hairline`). A label for every day
  stands in the middle of its day; dates a week apart stand where their day starts (`healthDayAxis`). A chart of
  the last days runs to the end of today, not to this moment, or today would have no label
  (`HealthRules.chartSpan`). A sleep's stage chart has a time every second hour; every hour when the sleep is under
  4 hours, and every 15 minutes when it's under one. Small charts in cards have no axes.
- Pressing and dragging selects a value (`chartXSelection`) and shows it above the chart, with
  `.sensoryFeedback(.selection, trigger:)`.
- A typical range is a `RectangleMark` band in the metric's colour at 0.12 behind the data.
- Every chart has an `accessibilityLabel` that says what it shows in one sentence, such as
  "Heart rate today, from 58 to 112 bpm."

## Health words

Say what a reading means, plainly, without diagnosing:

- Heart rate at rest: typically 60 to 100 bpm. Below or above: "Lower than typical" or "Higher than
  typical", plus "If you feel unwell, talk to a doctor."
- Blood oxygen: 95 to 100% is typical. 90 to 94% is "Lower than typical". Below 90% is "Low. If this
  repeats, talk to a doctor."
- Stress, on the band's 0 to 100 scale: 0 to 33 "Low", 34 to 66 "Medium", 67 to 100 "High".
- Sleep: total time asleep, time in each stage, how many times awake, and efficiency (time asleep over
  time in bed). Stages Tether worked out itself (the band sends none) always say "Estimated by Tether";
  the band's own sleep time is never changed by them. Times awake and efficiency show only for a night where
  something tells the time awake: its stages, or a gap between its parts. A night without stages says why.
- A stage's share is of the time asleep. The time awake shows its minutes only: the awake stages and the gaps
  between the night's parts, the same time that efficiency and the wake-ups count.
- A sleep belongs to the day it ended on. The day's night is its longest sleep that counts as one: 4 hours or
  more; or 30 minutes or more between midnight and 6:00; or 2 hours or more begun before 9:00. Any other sleep is
  a nap, and a day with only naps has no night. Parts up to 90 minutes apart are one sleep, up to 3 hours apart
  when the gap begins between midnight and 5:00.
- Only the night that ended today is "Last night". An older one has its date as its title ("Thu 24 Dec") and is "This
  night" in a sentence. A day without a night shows its longest nap: "Nap today", "Nap yesterday" or "Nap on Thu 24
  Dec", without "Your usual" beside it and without a bar among the last 7 nights.
- Resting heart rate is the lowest 10-minute average of the night that ended that day, so staying up late or
  leaving the band off never raises it. A day without a night has none. Only on the days before the first night
  Tether has (the band hands over its heart rates from before it was connected, but not the nights) is it the
  lowest between 1:00 and 6:00.
- Past times stay on the clock they were lived by: after a flight a night still says the bedtime the iPhone
  showed then.
- Tether keeps the details for 30 days, and each day's steps and each night's length, score and resting heart
  rate for 400 days. Delete health data lasts: what the band recorded before it stays out of later syncs.
- Say who wrote a line. The Health tab and the sleep notes are written by Tether's rules from the band's
  numbers, on the iPhone, and say so; nothing claims an AI wrote it until one does.
- An answer on the Health tab is about what was asked: a question that names blood oxygen, stress, heart rate
  or a sleep stage gets that number, also when it mentions the night or "normal". One about your usual bedtime
  or wake-up gets those times, and one about yesterday's steps starts with yesterday's. Times are in the
  iPhone's own style (12 or 24 hours), with the day's name when it isn't today. The last answer is made again whenever
  the data is read, when Tether comes back and at midnight, so "last night" is always last night.
- Shares shown together (sleep stages, heart rate zones) add up to 100: `SleepInsights.percents`. The Sleep
  screen, its notes and Ask take a night's shares from one place, `SleepInsights.shares`.
- "Your normal" (on screen, "Your usual") is the middle of the last 4 weeks and the range 8 in 10 days fell
  in, needing a week of days first. All three are whole numbers, the ones on screen: a value inside the printed range
  is never called above or below it. Each number counts its own: days with steps, and on Sleep and Heart rate the
  nights ("3 of 7 nights so far"). The range of steps, sleep and deep sleep never starts below 0. Compare
  today with it, not with fixed targets. Today's steps compare with past days' up to the same minute, the one
  of the last sync; not at all when that was over an hour ago, or before you usually have 100 steps. It lives
  on each number's own screen (steps, heart rate, sleep and deep sleep), as the "Your usual" card with the day
  or night on screen as a dot in the range, not as tiles of its own.
- The health status is a score from 0 to 100: last night's sleep against the sleep goal (40%), yesterday's
  steps against the step goal (30%) and today's resting heart rate against your normal (30%, 10 points off
  for each bpm more than 1 above your usual). A part without data leaves its share to the others. 80 and up
  is "Great", 60 to 79 "Good", 40 to 59 "Fair", under 40 "Low". Always say it's a rough guide written by
  Tether's rules, not a medical score. There is one score only: no second readiness score beside it. Its
  history scores each of the last 30 days the same way (that day's night, the steps of the day before, that
  day's resting heart rate against the normal of the 4 weeks before it); today's entry is the ring's own. Its best
  day is one with all three parts, while there is one: a day scored on its steps alone easily gets 100. The words of a
  day with fewer parts say which ("100, great, steps only").
  The line under the score never says that all is on track while the Worth a look card below it has something, last
  night was short or outside your usual range, or the resting heart rate is above it. It names only the parts that were
  scored, and suggests a walk only until today's goal is reached.
- Workouts count the time moving, not the pauses: the band records both. Pace is minutes a kilometre (or a
  mile, where the iPhone's region uses miles) on foot, speed on a bike. Time in each zone comes from the
  heart rate samples, each standing for the time moved since the one before, against the maximum in the
  profile; without one, the zones card asks for a birthday.
- Weeks start on the first day of the week in the iPhone's region. The week we're in is set against the
  same days of the week before, counting only the days that are over, sleep and resting heart rate up to last
  night, and workouts up to the last sync against those done by the same moment a week earlier, so a
  half-finished today never looks like a drop: "12% more than the same days last week". A past week is set
  against the whole week before it.
  Ask takes "this week" and "last week" from the same report; "lately" and "the last week" are the 7 days before today.
- The day of the last sync isn't over either when that was before today and nothing later is here
  (`HealthStore.openDay`): the rest of it is still on the band. Its steps are shown with the time they run up to, and
  count in no average, no usual range and no score until the next sync, or until they reach the goal.
- Streaks count today, and such a day, once it reaches the goal. "Goal reached on 25 of 26 days" counts the days
  with steps, and today: a day Tether has nothing from isn't a missed goal. The daily average on Steps leaves today
  out for the same reason, unless it's the only day. "The last 7 days" and "three nights running" go by the calendar:
  days without the band are among them, and no older days take their place.
- Sleep habits need 7 nights in the last two weeks before they name a usual time: the middle night, with
  most nights between the 10th and 90th percentiles. Of an even number it is halfway between the two middle
  ones, or the later one when they are more than an hour apart: after a change of shifts a time halfway
  between is one nobody kept. Within 30 minutes of it on average is "Steady", within an hour "Fairly steady",
  else "Irregular". Sleep owed is the goal less the sleep of each night recorded in the last 7 days. A short
  night is more than an hour under the goal; its resting heart rate and the steps of the day after are
  compared with the others' only with 3 of each in the last 30 days, last night's among them.
- An estimated night keeps the band's own time asleep, which the band counts from end to end. The time awake that
  Tether estimates lowers its efficiency, and the note under the numbers says so.
- "Usual" alone means yours. The shares of sleep stages from sleep research are "usual for adults".
- One step is "1 step" (`Format.steps`), a goal just missed is at 99% at most, and a workout's minutes are rounded the
  same everywhere (`Workout.minutes`).
- The profile stays on the iPhone, except in the backups the person turns on and a doctor's report they share,
  and says so. A chosen picture is checked, shrunk and saved as a new JPEG, so nothing from the original file
  comes along but its pixels.
- Each detail screen ends with: "Tether isn't a medical device. Readings come from your band and can be
  off."

## Words

- Name things the way people say them: "Notifications", "Your band", "Battery", not internal names.
- Buttons say what they do: "Connect band", "Send a test", "Open Shortcuts".
- Errors say what happened and what to do next, in Tether's voice, without apologising.
- An empty state says how to fill it: "Wear your band tonight to see your sleep here."
- Say that Tether works "in the background", never "when it's closed": iOS doesn't start it again after it was
  swiped away in the app switcher.

## Accessibility

- Every icon-only button has a label. Decorative images are `accessibilityHidden`.
- Group a value with its label (`.accessibilityElement(children: .combine)`).
- Check every screen at the largest text size: rows wrap, nothing is cut off. Use `ViewThatFits` or
  switch HStacks to VStacks at accessibility sizes (`AnyLayout` on `dynamicTypeSize.isAccessibilitySize`). A big
  number shrinks rather than breaks (`.lineLimit(1)` with `.minimumScaleFactor`).
- Touch targets are at least 44 by 44 points.
