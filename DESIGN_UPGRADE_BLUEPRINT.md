# EarnZI Design Upgrade Blueprint

**Flutter build spec · 26 December 2026**

## Read this first

This audit covers the six employer screens attached (06–11). Landing, auth, admin and worker screens were not included, so their specs in section 4 are targets rather than audits.

**Fix these before any repaint:**

1. Shifts dated 23 and 25 December still show `OPEN` on 26 December.
2. A worker’s pay was calculated from employer-entered times, with no visible worker confirmation.
3. An unverified employer account appears to have live shifts.

**Design idea:** Royal Blue carries structure. Every other colour means something: green is money, amber and coral mean “needs you”, cyan is momentum. The one memorable element is the shift track, the five-step stepper.

---

## 1. Design system tokens

```dart
import 'package:flutter/material.dart';

abstract final class EzColors {
  static const blue       = Color(0xFF2563EB); // actions, selected
  static const blueDeep   = Color(0xFF1D4ED8); // gradient start
  static const indigo     = Color(0xFF4338CA); // gradient end
  static const blueTint   = Color(0xFFDBEAFE);
  static const canvas     = Color(0xFFF3F6FF);
  static const surface    = Color(0xFFFFFFFF);
  static const border     = Color(0xFFDCE3F5);
  static const ink        = Color(0xFF0F172A);
  static const muted      = Color(0xFF475569);
  static const money      = Color(0xFF047857);
  static const moneyTint  = Color(0xFFD1FAE5);
  static const amber      = Color(0xFFF59E0B); // ink text only
  static const amberInk   = Color(0xFF92400E);
  static const amberTint  = Color(0xFFFEF3C7);
  static const coral      = Color(0xFFC2410C);
  static const danger     = Color(0xFFBE123C);
  static const cyan       = Color(0xFF22D3EE); // icons, or fill with ink text
  static const cyanOnBlue = Color(0xFF67E8F9); // text on brand gradient
  static const glass      = Color(0x1FFFFFFF); // stat tile on gradient
  static const glassEdge  = Color(0x33FFFFFF);
}

abstract final class EzGradients {
  static const brand = LinearGradient(
    begin: Alignment.topLeft, end: Alignment.bottomRight,
    colors: [EzColors.blueDeep, EzColors.indigo], stops: [0, 1]);
  static const money = LinearGradient(
    colors: [Color(0xFF047857), Color(0xFF0F766E)], stops: [0, 1]);
  static const attention = LinearGradient(
    colors: [Color(0xFFC2410C), Color(0xFFBE123C)], stops: [0, 1]);
}

abstract final class EzSpace {
  static const xs = 4.0, s = 8.0, m = 12.0, l = 16.0, xl = 24.0, xxl = 32.0;
}
abstract final class EzRadius {
  static const chip = 8.0, control = 12.0, card = 16.0, hero = 24.0;
}
abstract final class EzShadow {
  static const card  = [BoxShadow(color: Color(0x0F1E3A8A), blurRadius: 8,  offset: Offset(0, 2))];
  static const hero  = [BoxShadow(color: Color(0x3D1D4ED8), blurRadius: 24, offset: Offset(0, 8))];
  static const sheet = [BoxShadow(color: Color(0x1A1E3A8A), blurRadius: 24, offset: Offset(0, -4))];
}
```

### Colour use (60-30-10)

| Share | What | Where |
| :--- | :--- | :--- |
| 60% | Blue-tinted canvas and white cards | Backgrounds, lists, forms |
| 30% | Royal Blue and Indigo | Heroes, headers, primary buttons, track, selected states |
| 10% | Emerald, amber/coral, cyan | Pay, attention, urgency, streaks |

- One gradient hero per screen. Lists stay white so the hero stands out.
- White text passes WCAG AA on all three gradients, including 12% glass tiles on the brand gradient. Never put white on `#10B981`, amber or cyan.
- Glass is a flat translucent fill. Skip `BackdropFilter`, which is costly on low-end Android.
- Status is never colour alone: always pair it with an icon or word.

### Category colours

| Category | Icon and text | Tint | Material icon |
| :--- | :--- | :--- | :--- |
| Events | `#6D28D9` | `#F3E8FF` | `celebration` |
| Cafe / Hospitality | `#9A3412` | `#FFEDD5` | `local_cafe` |
| Retail | `#0F766E` | `#CCFBF1` | `storefront` |
| Promotions | `#BE185D` | `#FCE7F3` | `campaign` |
| Urgent Surge | `#BE123C` | `#FFE4E6` | `bolt` |
| Remote | `#0369A1` | `#E0F2FE` | `laptop_mac` |
| Other | `#334155` | `#F1F5F9` | `work_outline` |

Use a 40 dp icon container with radius 12. All pairs pass 4.5:1. Urgent is an overlay badge, so an urgent cafe shift keeps its cafe icon.

### Typography

Bundle Manrope, Noto Sans Sinhala and Noto Sans Tamil as assets so the first launch needs no font download.

```dart
TextStyle ez(double size, FontWeight w, {double height = 1.4}) => TextStyle(
  fontFamily: 'Manrope',
  fontFamilyFallback: const ['NotoSansSinhala', 'NotoSansTamil'],
  fontSize: size, fontWeight: w, height: height, color: EzColors.ink,
);
```

| Role | Size / weight | Use |
| :--- | :--- | :--- |
| Display | 32 / 800 | Earnings, hero pay |
| Headline | 24 / 700 | Screen title |
| Title | 18 / 700 | Card title |
| Body | 16 / 500 | Content |
| Label | 14 / 700 | Buttons, chips |
| Caption | 12 / 600 | Meta, track labels |

- Use `FontFeature.tabularFigures()` on money and timers.
- For Sinhala and Tamil, use line height 1.5–1.6, no letter spacing, and no fixed-height text containers.
- Leave about 40% extra width for translations. Buttons use a 48 dp minimum height and may wrap to two lines.
- Test at text scale 1.3 on a 360 dp screen.

---

## 2. Shift stepper and action matrix

**Track:** Booked → Confirmed → Checked In → Completed → Paid. Done steps are solid blue with a tick, the current step has a ring, and future steps are grey outlines. Show all five labels if they fit. Otherwise label only the current and next steps.

**One resolver:** both roles use a pure function such as `resolve(assignment, serverNow)` that returns step, primary action and hint. Never decide this from the phone’s clock.

### Worker

| State | Step | Primary (right) | Quiet actions | Hint |
| :--- | :--- | :--- | :--- | :--- |
| Applied | None | None | Chat, Withdraw | Waiting for employer confirmation |
| Booked, before T-3h | 1 | None | Chat, Maps, Cancel | We’ll ask you to confirm 3 hours before |
| Booked, from T-3h | 1 | Confirm Attendance | Chat, Maps, Cancel | Confirm so your spot is safe |
| Confirmed, before T-1h | 2 | None | Chat, Maps, Cancel | You’re set for 8:00 AM |
| Confirmed, from T-1h | 2 | Heading to Workplace | Chat, Maps, Cancel | Tell your employer you’re on the way |
| Check-in window | 2 | Check In | Chat, Maps | Check in when you reach the workplace |
| Working | 3 | Check Out (from end −15 min) | Chat, Leave early | Shift ends at 4:00 PM |
| Completed, unpaid | 4 | None | Chat, Summary | Waiting for your payment of Rs. X |
| Employer marked paid | 4 | I Received Rs. X | Chat, Report problem | Check the amount first |
| Paid | 5 | Rate Employer (once) | Summary | Paid. Nice work! |
| Cancelled, released, no-show | Banner replaces track | Find Another Shift | Chat | State the reason |

### Employer, in priority order

| Group | State | Primary (right) | Left or quiet | Hint |
| :--- | :--- | :--- | :--- | :--- |
| 1. Standby response | Standby worker replied | Accept | Chat, Decline | Can cover your open slot |
| 2. No-show risk | Unconfirmed at T-2h, or absent 10 min after start | Call Standby | Chat | Not confirmed. Starts in 1h 50m |
| 3. Check-in | Start time reached | Mark Arrived | Chat | Has this worker arrived? |
| 3. Check-out | End time reached | Confirm Hours | Chat, Edit | Check the times before confirming |
| 3. Payment | Completed, unpaid | Mark Paid · Rs. X | Chat, Summary | Pay the worker, then mark it here |
| 4. Booked | By start time | None | Chat, Details | Check-in opens at 7:45 AM |
| 5. Applicant | Pending | Accept | Chat, Decline | Applied 20 min ago |
| 6. History | Paid, collapsed | None | Summary, Re-book | Worker confirmed payment |

One change to your ordering: completed but unpaid stays in group 3. Collapsing it would hide money still owed.

**Suggested rules to add:**

- Check-in window: 15 minutes before to 30 minutes after start, within about 150 m. If GPS fails, the employer can mark arrival.
- Bookings made after T-3h count as confirmed and are never auto-released.
- T-3h to T-2h is only a one-hour confirm window. Send a push at T-3h and a second reminder at T-2h 30m.

```dart
Row(children: [
  Expanded(flex: 2, child: OutlinedButton.icon(
    onPressed: onChat,
    icon: const Icon(Icons.chat_bubble_outline),
    label: const Text('Chat'))),
  if (action != null) ...[
    const SizedBox(width: EzSpace.m),
    Expanded(flex: 3, child: FilledButton(
      onPressed: action.run, child: Text(action.label))),
  ],
])
```

---

## 3. Critical UX, logic and security fixes

### P0: trust, money and safety

| What the screens show | Fix |
| :--- | :--- |
| 23 and 25 Dec shifts are OPEN on 26 Dec, with Cancel Shift. The 25 Dec shift still offers Call Standby Pool. | A server job marks shifts ended. Apply, standby and cancel requests are rejected after end time. |
| Rs. 517 equals Rs. 4,000 × 62/480. Pay appears pro-rated to the minute from “Employer-entered” times. If this was posted as daily pay, the worker got 13% of it. | State the pay rule before booking and show the sum on the receipt. Worker confirms or disputes edited times. Log who changed what and when. |
| “Paid · Cash” appears as final, with no sign the worker agreed. | Show “Marked paid” until the worker confirms the amount. |
| Profile says “Not Verified Yet” while open shifts exist, and the button implies verification only speeds up posting. | Enforce verification on the server, or label these shifts “Unverified employer”. Workers travel to these addresses. |

### P1: broken or misleading

| What the screens show | Fix |
| :--- | :--- |
| White text on the green Shift Summary button looks like `#10B981`, about 2.5:1. It fails AA. | Make Summary a text button. Use `#047857` for solid green. |
| The `9+` badge covers the notification bell. | Use `Badge` with an offset and a 48 dp target. |
| Applicants still shows `9+` while open. | Check that unread state clears; count only items needing action. |
| Selected “Daily Shift Pay” looks disabled; unselected “Hourly Rate” looks active. | Selected is solid blue with white text. |
| Favorites First and Private Only are offered with zero favorites. | Disable them with “Add a favorite first”, or the shift may reach nobody. |
| Transport Allowance has no amount. “Instant Payout” is promised, but the payment shown is cash in hand. | Require an amount. Rename to “Same-day pay”. Default perks to off. |
| Start defaults to 8:00 AM today. | Block past start times and default to the next valid slot. |
| Map text says “Full-Screen Pin”; the button says “Expand & Drag Pin”. No map attribution is visible. | Use one name. Show the tile provider’s attribution (OpenStreetMap requires it). |
| Crew opens the Applicants layout with one shift’s card above Favorite Crew. | Make Crew its own screen. |
| `OPEN` is blue on one screen and green on another. Headers, “EarnZI/Earnzi”, “Filled/Confirmed/Booked” and “1-tap/1-click” vary. | One status component, one app bar, one glossary. |
| Red Cancel Shift repeats on every card. | Move it to `⋮` with a confirm sheet that names who will be notified and asks why. |

### Not visible in screenshots: verify in code

- NIC images sit in private storage, open only through short-lived links, with access logged and a deletion rule.
- Backend rules enforce role and ownership, not just the UI.
- Check-in and check-out use server timestamps and flag mocked locations.
- Phone numbers stay hidden until booking.
- One person cannot be both employer and worker on a shift.
- Standby calls are rate-limited.
- Data protection: core processing and controller duties under Sri Lanka’s PDPA start on 1 January 2027 (law firm summary). Have a lawyer check your notices, NIC and location handling, retention and breach process.

---

## 4. Screen-by-screen upgrades

### Posted Shifts (06)

- Top: coral Needs Attention banner with a count and one button to the most urgent item. Hide it when empty.
- Tabs: Needs you, Upcoming, Past.
- Card: category icon, sentence-case title, role, date and time.
- Replace the bar with one segment per slot: green confirmed, amber unconfirmed, grey open.
- Show pay in emerald with its unit: “Rs. 4,000 / day”.
- One contextual button such as “Review 1 Applicant”. Tapping the card opens details.

### Applicants and Attendance (07)

- Turn the shift card into a brand-gradient Next Shift hero with glass tiles: Filled, Working, Starts in.
- Replace “⇅ Shift” with a named shift switcher: “Cash Receipt QA Test ▾”.
- Show Call Standby only when a slot is open and the shift has not ended.
- Move Auto-Release into shift settings and show its state as a small chip.
- Replace “Live updates — no refresh needed” with a “Live” dot.
- Worker card: name on one line, rating with count underneath, heart alone at top right, then the track.
- Pay box shows “1h 02m × rate = Rs. 517”. Chat stays left; the current action goes right.

### Post a Shift (08–09): three steps

Hide the bottom navigation during this flow. Use a sticky bar with Back on the left and a wider Continue on the right, under a live total such as “3 workers × Rs. 3,200 = Rs. 9,600”.

| Step | Content |
| :--- | :--- |
| 1. Role and time | Category tiles, optional title, date, start and end, computed duration |
| 2. Place and pay | Venue, map pin, landmark, pay type, amount, slots |
| 3. Workers and perks | Visibility, booking mode, perks, safeguards, preview of the worker’s card, Post Shift |

- Map sheet: full-screen map with a draggable bottom sheet. Collapsed shows address and Confirm Pin. Expanded shows search, venue and landmark.
- Show the amber pin warning until a pin is set, then a green “Pin set”.
- Set the Public chip’s tick to white.
- Explain Gold and Pro behind an info icon. Simplify to “Pro workers list first, then Gold, then by time applied.”
- Group toggles under Perks and Safeguards. Auto-release reads “Unconfirmed workers lose their spot 2 hours before start.”

### My Crew (10)

- Remove the shift card and the Shift Crew tab.
- Empty state: 96 dp blue-tint circle with a group-and-heart icon. Title “Build your go-to crew”. Body “Save good workers and invite them first next time.”
- CTA: “View Completed Shifts”, or “Post a Shift” if there are none.
- Below it, list “Worked with you before” with a one-tap heart.

### Employer Profile (11)

- Brand-gradient header: ringed avatar, name, town, verification chip.
- Glass stats: Shifts posted, Fill rate, Worker rating, Paid on time. Show “—” without data; never invent scores.
- Replace the verify button with a checklist card: Phone, NIC, Business (if applicable), with one next action.
- Add rows for business details, payment history, language (English, සිංහල, தமிழ்), notifications, help and safety, privacy and account deletion.
- Format the phone as `+94 70 569 1210`. Put Sign Out last as a quiet text button.

### Bottom navigation (all)

Use Material 3 `NavigationBar` with a blue-tint pill indicator. This replaces the oversized grey circle that clips at the edges. Keep Post as a filled blue circle.

### Screens not attached: target specs

| Screen | Target |
| :--- | :--- |
| Landing | Gradient hero: “Find a shift today.” Buttons “I want to work” and “I want to hire”, one sample shift card, language switch. |
| Auth | Phone and OTP with autofill and resend timer. Choose role once. Ask for NIC only when needed. |
| Worker home | Next Shift gradient hero with track, one action and hint. Then category chips and shift cards with pay, distance and employer verification. |
| Worker map | `DraggableScrollableSheet` snapping at 25%, 55% and 92%, with the shift card and Apply. |
| Earnings | Gradient card “Earned this month”. Avoid “wallet balance” unless EarnZI actually holds money. Paid history in emerald. |
| Worker profile | Gradient header: shifts completed, on-time rate, rating, streak in cyan. |
| Admin | Dense and calm. Queues for verification, disputes, no-shows and stale shifts. NIC masked by default. |

Empty states everywhere: tinted icon container, one motivating line, one action, then useful fallback such as nearby shifts.

---

## 5. Shimmer, motion and haptics

```dart
Duration ezDuration(BuildContext context, int ms) =>
  MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: ms);
```

| Moment | Motion | Haptic | Animations disabled |
| :--- | :--- | :--- | :--- |
| Loading | Three card-shaped skeletons, 1.2 s sweep | None | Static skeletons |
| Step advances | Connector fills over 450 ms, `easeOutCubic` | None | Jump to new state |
| Action changes | `AnimatedSwitcher`, 220 ms fade and 8 dp slide, keyed by action | None | Instant swap |
| Check in or out | Button spinner, then tick after the server confirms | `mediumImpact` on success | Instant tick |
| Action fails | Inline error with Retry | `heavyImpact` | Same |
| Payment confirmed | Amount counts up over 600 ms | `lightImpact` | Final amount |
| Chip or toggle | Standard Material | `selectionClick` | No extra motion |

Do not loop pulses on alerts. Do not start the shimmer controller when animations are disabled.

---

## Build order and done checks

1. P0 fixes.
2. Tokens, app bar, status chip and navigation.
3. Action resolver, `ShiftTrack` and action row, with unit tests for every matrix row.
4. Screens: Attendance, Posted Shifts, Post flow, Crew, Profile.
5. Motion and haptics.

**Done means:** ended shifts offer no live actions; no card shows two primary buttons; all three languages fit at 360 dp and text scale 1.3; and the app works with animations disabled.
