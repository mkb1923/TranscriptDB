# TranscriptDB v3 | Student Information System

**COME301 · Group 9 · Engineering specification · 13 December 2026**  
**Scope** — Upgrade the existing SQL Server and ASP.NET Core application for four-year undergraduate programs.  
**Source of decisions** — Q1–Q64 and the team's subsequent corrections. The English role name remains **Registrar**.  
**Intended triage label** — `ready-for-agent`. This document records requirements. It does not certify implementation, successful tests or publication to an issue tracker.

## Problem Statement

Students need to know which courses they can take, what counts toward graduation and why their results change. In v2, a student requests courses one at a time through the Registrar. The timetable can block an otherwise valid registration, and an elective list may leave no real choice. A change to the current program can alter the obligations of earlier cohorts. A student who passed a prerequisite and later failed a repeat may lose eligibility when the GPA policy changes.

Instructors can enter a score before assessment weights total 100%. That score can freeze the plan and leave no way to add the remaining assessments. An administrator can finish a section while students still need results. Attendance entry and reporting can disagree about which sessions count. Students and staff need the same academic rules in registration, grading, transcripts and graduation.

The team must extend a working codebase without losing academic history. A fresh Windows installation and an upgrade from v2 both need reproducible evidence. The original archive and the submitted Phase 1 report must remain intact.

## Solution

Give each student a dated program membership, the curriculum for their intake and an assigned advisor. Let the student plan a whole semester, see exact reasons for warnings and blocks, reserve seats upon submission and receive one advisor decision. Let instructors publish a complete assessment plan before entering grades. Students see final and make-up marks separately and can trace their GPA, attendance and earned ECTS to recorded attempts.

The Registrar handles exceptions, formal corrections, documents and graduation. Administrators maintain structure, users and policy. All roles use the existing bilingual interface, backed by shared SQL Server rules. Official documents and graduation records preserve their issuance-time content.

### How to read this specification

- **US** identifies a user story, **D** a design decision and **AC** an observable acceptance criterion. These identifiers remain stable when the work is split into tickets.
- **Required** behavior comes from the team's decisions. **Proposed defaults** in Further Notes make unselected edge cases visible. They are engineering proposals, not university regulations or decisions already made by the team.
- **Course** means a catalog identity. **Offering** means one section of that course in one semester. **Enrollment** means a student's attempt in that offering. **Assessment result** means one score version. **Final grade** means the issued outcome of an attempt. A final exam is just one assessment.
- **Local credits** weight GPA. **ECTS (AKTS)** measures course load and graduation progress. **GPA** refers to a semester and **CGPA (GNO)** to cumulative performance unless qualified.

## User Stories

### Academic structure and advising

1. As an Administrator, I want each department linked to a faculty, so that every program has a complete institutional hierarchy.
2. As an Administrator, I want a department to offer several programs, so that programs can differ without duplicating the department.
3. As an Administrator, I want one catalog course shared across programs, so that common courses keep a single identity.
4. As an Administrator, I want to publish curricula by intake, so that later requirements leave earlier cohorts intact.
5. As a Student, I want a semester plan with required courses and elective pools, so that I can choose among genuine alternatives.
6. As a Student, I want local credits and ECTS shown separately, so that I understand both GPA weight and workload.
7. As a Registrar, I want to create an account, student identity and initial program membership together, so that incomplete registrations are avoided.
8. As a Registrar, I want to record program changes with dates, so that past enrollments keep their academic context.
9. As a Registrar, I want to record status changes with reasons, so that leave, suspension, withdrawal and dismissal remain distinguishable.
10. As a Registrar, I want to replace an advisor without losing assignment history, so that responsibility is clear for every period.
11. As an Instructor, I want an advisor workspace for my assigned students, so that I can advise them without access to unrelated records.
12. As an Administrator, I want Fall, Spring and Summer calendars with dated windows and offering exceptions, so that actions follow published deadlines.

### Scheduling and registration

13. As an Administrator, I want buildings, rooms, types and capacities, so that staff schedule classes in suitable spaces.
14. As an Instructor, I want separate theory, laboratory and practical meetings with their own teachers and rooms, so that a single section can represent all teaching activities.
15. As a Student, I want to compare sections, instructors, free seats and times, so that I can build a workable timetable.
16. As a Student, I want an editable semester basket before submission, so that planning does not consume other students' seats.
17. As a Student, I want a preview of my timetable, local-credit total, ECTS load, repeated courses and missing prerequisites, so that I can correct the plan before submitting.
18. As a Student, I want a warning when classes overlap, so that I can knowingly keep both classes.
19. As a Student, I want to see precisely which exam times conflict, so that I can choose a valid section.
20. As a Student, I want to choose whether to repeat an earlier failed course, so that I can plan my own workload.
21. As a Student, I want an earlier valid pass to satisfy a prerequisite after a failed retake, so that switching CGPA policy does not erase eligibility.
22. As a Student, I want to see the ECTS ceiling associated with my CGPA, so that a rejected selection is understandable.
23. As a Student, I want a low-load warning without an automatic block, so that a small remaining graduation load is possible.
24. As a Student, I want to take eligible upper-semester courses, so that strong performance can support early completion.
25. As a Student without an advisor, I want to prepare my basket and see who can resolve the missing assignment, so that I can make progress before approval.
26. As a Student, I want to submit the whole basket once and reserve available places, so that another approval cannot consume my reserved seat.
27. As a Student, I want to retract a pending request, so that I can revise my choices and release seats.
28. As an Academic Advisor, I want to review a student's full course load, transcript, attendance and graduation progress, so that my decision reflects their situation.
29. As an Academic Advisor, I want to approve the package or return it with an explanation, so that the student receives one clear outcome.
30. As a Registrar, I want a narrow, reasoned exception process, so that I can resolve legitimate cases without bypassing hard constraints.
31. As a Student, I want to change section atomically, so that a failed move leaves my current place intact.
32. As a Student, I want to drop during add/drop or withdraw by the later deadline, so that the transcript reflects the correct academic consequence.

### Teaching, assessment and attendance

33. As an Instructor, I want to define assessments and weights before scoring, so that every student is graded against the same complete plan.
34. As an Instructor, I want to enter scores in bulk as private drafts, so that I can correct data before publication.
35. As a Student, I want to see published scores and their contribution, so that I can check the calculation.
36. As an Instructor, I want a configurable final-exam threshold, so that different offerings can apply different rules.
37. As a Student, I want my original final and make-up result displayed separately, so that replacement of a weight never erases a mark.
38. As a Student, I want my previous result preserved if I skip the make-up, so that non-participation is distinct from earning zero.
39. As an Instructor, I want to record attended, late, absent and excused time for eligible meetings, so that attendance reflects actual teaching hours.
40. As a Student, I want separate attendance summaries for theory and practical teaching, so that one component cannot conceal another's deficit.
41. As a Student, I want advance absence warnings and a visible incomplete-data indicator, so that I can act before reaching the limit.
42. As an Instructor, I want to see which records prevent finalization, so that I can resolve missing scores or attendance.
43. As an Administrator, I want to see unresolved enrollments before closing a section permanently, so that teaching staff retain access until their work is complete.
44. As an Instructor, I want to request a reasoned grade correction, so that mistakes can be repaired without losing previous versions.
45. As a Registrar, I want to approve or reject grade corrections with a traceable decision, so that outcomes have an accountable author.
46. As an Instructor, I want roster and class-performance statistics derived from eligible results, so that incomplete attempts do not distort averages.

### Academic records, documents and completion

47. As a Student, I want every academic attempt visible in its original term, so that I can understand my complete record.
48. As a Student, I want GPA calculations based on local credits frozen at offering time, so that later catalog changes do not alter earlier results.
49. As a Student, I want conditional passes clearly identified, so that I know why a DC or DD may no longer earn credit.
50. As a Student, I want a target-CGPA simulator using my own attempts and current policy, so that I can estimate the effect of repeats.
51. As an Administrator, I want to preview affected students before changing repeat policy, so that I understand the academic consequences.
52. As a Student, I want an itemized graduation checklist, so that missing compulsory courses and elective-group deficits are visible even at 240 ECTS.
53. As a Registrar, I want an automatically populated graduation-candidate queue, so that I can review eligible students.
54. As a Registrar, I want to finalize graduation once and retain the supporting record, so that later policy changes cannot rewrite an award.
55. As a Graduate, I want continued access through my active account, so that I can retrieve my academic history.
56. As a Student, I want an immediate unofficial transcript and downloadable class and exam schedules, so that I can use them without staff intervention.
57. As an active Student, I want an enrollment certificate, so that I can demonstrate my current status within the prototype.
58. As a Student, I want to request an official transcript and track the decision, so that I know when my document is available.
59. As a Registrar, I want to issue a fixed transcript or give a rejection reason, so that a verification code always refers to the same content.
60. As a document recipient, I want to check a code or scan a QR symbol, so that I can validate the demo document without viewing a private academic file.

### Experience and operation

61. As a signed-in user, I want a dashboard for my responsibilities, so that pending decisions and upcoming events are easy to find.
62. As a signed-in user, I want Turkish and English, dark and light themes and usable mobile layouts, so that the application fits my device and preferences.
63. As a Student, I want in-app notifications for relevant changes, so that I do not need to check every page manually.
64. As an Instructor, I want announcements restricted to my offerings, so that only the intended audience receives them.
65. As an Administrator, I want university-wide announcements, so that all users receive common notices.
66. As an Administrator, I want account management, access review and audit history, so that I can administer the system without editing academic grades.
67. As a project maintainer, I want a repeatable Windows setup and start command, so that a clean checkout can run the application.
68. As a project maintainer, I want a recoverable, repeatable upgrade, so that v2 records survive migration.
69. As a tester, I want an isolated database and reproducible fictional scenarios, so that checks cannot damage the working database.
70. As a project maintainer, I want a GitHub-ready source tree and setup guide, so that another developer can reproduce the same system without receiving local secrets.

## Implementation Decisions

### D01 · Baseline and boundaries · Q1–12, Q27, Q64

- Extend TranscriptDB v2 as a four-year bachelor's OBS prototype using Microsoft SQL Server, ASP.NET Core 8 MVC, Dapper, Razor, CSS, JavaScript and QuestPDF. Keep the existing web application and database as the two deployment units.
- SQL Server owns academic rules, unique constraints, concurrency, state transitions, snapshots and audited writes. MVC handles authenticated interactions, localization, request validation and rendering. Dapper maps the existing stored-procedure and read-model contracts. Reuse one rule for all write paths that make the same decision.
- The existing archive contains 35 tables including audit history. Source inspection identified 88 unique procedures, 17 functions and 11 views. These are baseline counts, not targets. Retain working parts, change affected dependencies together and record before/after outcomes.
- Inventory callers, result columns, permissions, jobs, reports and affected tests before schema replacement. Each added table must serve a named operation or integrity requirement. Keep the submitted Phase 1 document intact. Record design deltas for later Phase 2 use.

### D02 · Identities, organization and curriculum · Q13–23

- Preserve one user identity with many role memberships. Each student or instructor profile refers to exactly one account. Each account has at most one profile of each kind. Keep account access independent of academic status.
- Each department belongs to exactly one faculty. A department owns many programs, courses and instructors. Each catalog course has one owning department and may appear in multiple programs.
- A student has dated program memberships, with at most one active primary program. Bind each membership to one curriculum of that program, its admission semester and, when applicable, its end and graduation terms. Bind attempts to the corresponding membership. Reject enrollment before admission or outside the applicable membership.
- Keep dated changes with actor and reason for Active, OnLeave, Suspended, Withdrawn, Transferred, Dismissed and Graduated. One student's withdrawal from a course differs from leaving a program. Program changes preserve the old record and its attempts.
- Version curricula by intake. A curriculum lists courses, recommended semester and required or elective status. Each elective group has an ECTS minimum and an eligible course set. Publishing a new intake leaves existing memberships unchanged. A completion contributes at most once to ECTS and cannot fill two group quotas at once.
- Every active membership needs one current advisor. Registrar assigns an Instructor, closes the old interval when replacing the advisor and prevents overlapping assignments. A missing assignment remains visible as an administrative exception. Permit basket preparation, withhold ordinary submission, and keep the Registrar's reasoned exception path.
- Store local credit and ECTS separately. Freeze both values and the published grading scheme on the offering. Keep historical values when catalog entries change. Do not invent missing credit values during migration.

### D03 · Calendar and timetables · Q24–26, Q40–41

- Academic years contain Fall, Spring and Summer semesters. Store term boundaries, registration, add/drop, withdrawal deadline, finals, make-ups and grade finalization. Apply explicit offering overrides to the relevant windows. Show the effective dates used in decisions.
- One course can open several sections per semester. Each offering has one attendance policy, at least one instructor before opening, and multiple instructors or assistants through teaching assignments. Use one enrollment for the entire section, including all theory, laboratory and practical meetings.
- A meeting identifies the weekday, interval, type, teacher and location. Physical rooms have a building-scoped unique identifier, capacity and type. Recognize classrooms, laboratories, amphitheaters and online delivery. Normalize room references in scheduled meetings, actual sessions and exams. Keep one authoritative scheduled exam date for each assessment.
- Intervals that touch at an endpoint are allowed. **Overlapping classes for a student produce a warning and remain selectable.** Reject student exam overlaps, simultaneous assignments for the same instructor, conflicting room bookings and capacity violations. Check recurring meetings on overlapping dates and dated exams against relevant bookings.
- Apply the same distinction when creating or editing a timetable, scheduling an exam, assigning an instructor, registering a student, approving a basket or moving a section. An exam planned before enrollment must be checked again when adding the student.

### D04 · Registration eligibility · Q31–40, Q46

The catalog shows active, open offerings for the applicable registration term and effective window. Use the student's curriculum to offer required courses, outstanding earlier courses, available electives, eligible advanced courses and repeats. Shared courses qualify through curriculum membership. Exclude unrelated courses from normal registration.

| CGPA used for load | Maximum ECTS |
|---|---:|
| No CGPA yet | 30 |
| Below 1.80 | 30 |
| 1.80 to below 2.50 | 36 |
| 2.50 to below 3.00 | 39 |
| 3.00 through 4.00 | 45 |

- Make these ceilings configurable. Count the final proposed load including existing registrations and reserved additions. Exclude dropped courses. Count a section swap only once. Below 15 ECTS, warn and permit submission.
- A student chooses whether to repeat a failed course. Earlier failures do not force priority over current-semester choices. For upper-semester courses require CGPA at least 3.00, no earlier failed compulsory courses outstanding, prerequisites, the ECTS ceiling and advisor approval.
- Store direct course-level prerequisites. All specified courses must be satisfied. Reject self-links and cycles, including cycles formed by a multi-row change. Follow indirect dependencies for explanation.
- A valid passing attempt in any completed term satisfies a prerequisite, independent of which attempts count for CGPA. Use the current valid grade version for each attempt. A later FF does not erase an earlier BB. Apply the conditional-pass rule to DC and DD. Keep grade corrections distinct from a later retake.
- Enforce one non-dropped attempt per student, course and semester across sections. Preserve v2's protection against parallel in-progress attempts for the same course. Recheck student status, membership, offering state, calendar, prerequisites, exam conflicts and seats at the final write.

### D05 · Basket, reservations and changes · Q28–30, Q42–46

| Action | Required outcome | Seat effect |
|---|---|---|
| Edit draft | Show the complete plan, credit totals, meetings, seats, repeats, warnings and reasons for blocks | None |
| Submit | Validate the whole plan and identify its advisor in one transaction | Reserve each requested place or reserve none |
| Advisor approves | Revalidate and create the package's enrollments atomically | Convert holds to occupied seats exactly once |
| Advisor returns or rejects | Save the reason and notify the student. A returned plan can be edited | Release holds |
| Student retracts or a hold expires | Retain the decision history and show the new status | Release holds once |
| Approved add/drop | Apply only the authorized changes to the existing plan | Reflect the committed difference |
| Change section | Validate the target, then commit both sides together | Keep the old place on any failure |
| Drop | Retain the administrative row and omit it from transcript and GPA | Release the place |
| Withdraw | Keep a dated W on the transcript, outside GPA | Preserve the historical place |

- The semester package contains its own items. Each item links to the correct offering and, upon approval, an enrollment for the same student and offering. Preserve legacy individual decisions as history. A single-course request must follow the same academic checks.
- A draft never reserves seats. Serialize contenders for the same seats and student load. Count unexpired holds and occupied places together. Protect against duplicate submissions, duplicate decisions and a decision racing expiry. Never approve a partial basket. A failed approval leaves no partial enrollment.
- The assigned advisor gives the ordinary final approval. No second Registrar approval is needed. Advisors can explain and return a package. They cannot add courses on the student's behalf, change grades by virtue of advising, graduate students or override policy.
- Registrar exceptions are limited to authorized load, registration date and missing advisor approval cases. Record scope, actor, reason and time. There is no compulsory failed-course priority to waive. A student class overlap already qualifies as a warning. No exception may bypass prerequisites, exam conflicts, physical capacity, duplicate enrollment or instructor and room constraints.
- Separate add/drop and withdrawal windows. Record the participation end date so later attendance stops accruing. A released place must never be freed twice.

### D06 · Assessment, exams and grading · Q47–52, Q56

Use absolute grading and versioned, nonoverlapping score bands covering every score from 0.00 to 100.00. Round the weighted score to two decimal places before band selection. The default v3 scale is a new version.

| Score | Letter | Points | Academic result |
|---|---|---:|---|
| 90.00–100.00 | AA | 4.00 | Pass |
| 85.00–89.99 | BA | 3.50 | Pass |
| 80.00–84.99 | BB | 3.00 | Pass |
| 75.00–79.99 | CB | 2.50 | Pass |
| 70.00–74.99 | CC | 2.00 | Pass |
| 65.00–69.99 | DC | 1.50 | Conditional |
| 60.00–64.99 | DD | 1.00 | Conditional |
| 50.00–59.99 | FD | 0.50 | Fail |
| 0.00–49.99 | FF | 0.00 | Fail |
| Attendance disqualification | DZ | 0.00 | Fail, no make-up |
| Withdrawn | W | Excluded | Historical entry |
| In progress | IP | Excluded | Unfinished attempt |

1. The assigned instructor builds a draft plan with midterm, final, quiz, homework, project, laboratory and presentation components as applicable. Store positive maximum scores and percentages. Require a complete 100% plan before **any** score entry. Freeze the published plan and permit draft scores only after publication.
2. Allow transactional batch entry. Reject scores outside their assessment maximum. Keep draft scores invisible to students. Publishing exposes the results and sends notifications. Retain the author, timing and reason for revisions. Never treat a missing result as a numeric zero.
3. Compute the weighted score as the sum of each earned score divided by its maximum and multiplied by its percentage weight. The per-offering final threshold defaults to **35 out of 100**. It can be changed or disabled. Exempt plans with no final. A result below the applicable threshold fails even if the weighted average would pass.
4. Allow make-ups for FF, FD or failed threshold, excluding DZ. Retain both results. Upon a recorded make-up, the final contributes zero and the make-up receives exactly the final's original weight. The same threshold applies. An absent participant keeps the original final contribution. A recorded zero is an actual result. Never mutate the published plan for the whole class to implement one student's substitution.
5. Resolve applicable make-ups before issuing final grades. Show blocking reasons for missing evidence. Require one current issued grade per completed enrollment. Refuse to finish an offering while unresolved registered students remain, including through direct authorized database operations.
6. Route official corrections through reasoned instructor requests and Registrar decisions. On approval retire the prior current version, issue replacement score and grade versions as applicable and recalculate live academic views in a transaction. On rejection retain the current results. Issued documents stay unchanged.

### D07 · GPA, eligibility and analytics · Q38, Q48–49, Q53–54

- Semester GPA equals the sum of grade points times the offering's frozen local credits divided by the corresponding credit sum for that semester. Include completed graded attempts even when a later repeat exists. Display an unavailable average when the denominator is zero.
- For CGPA, first restrict attempts to the reporting semester and earlier terms, then select attempts per course. **LATEST** uses the latest completed attempt and is the default. **BEST** chooses the highest grade points and breaks ties by recency. **ALL** includes every completed attempt. Use deterministic chronological ties. Unfinished, withdrawn and dropped rows cannot replace an earlier completed result.
- Include DC, DD and FD at their actual point values, and FF and DZ at zero. Compute CGPA before determining whether DC and DD earn a pass. At CGPA of 2.00 or greater they pass. Below 2.00 they do not. Keep the original letter and GPA contribution in either case.
- Track three distinct outcomes for each course — its GPA contribution, satisfaction of prerequisites and earned graduation ECTS. Count ECTS once per eligible curriculum course. Never sum ECTS across repeat attempts. See Further Notes for treatment of a failed repeat when awarding ECTS.
- Show every academic attempt chronologically with semester and cumulative figures. Recompute each historical trend at its own cutoff. Reuse v2's policy-impact preview and confirmation before changing repeat policy. Protect frozen records.
- The target-CGPA simulator uses the student's own eligible attempts, incoming local credits and applicable replacement rules. For BEST, evaluate improvement per course. State assumptions for future grades, report when a target cannot be reached, and handle zero incoming credits without division. Class averages use current completed results per offering. Preserve difficulty bands and show unclassified when no average exists.

### D08 · Attendance and eligibility · Q41–42, Q55

- Measure taught duration for each eligible session using consistent time units. Evaluate theory at 70% minimum attendance and laboratory and practical teaching at 80% each. Thresholds are configurable. Exact equality meets the requirement. Do not round a deficit into compliance.
- Only held sessions for the same offering within the enrollment period count. Prevent recording future meetings, pre-enrollment sessions and sessions after withdrawal. Exclude cancelled meetings. Separate present, late, absent, excused and unrecorded time. Show recorded and expected time separately. A missing mark remains unknown.
- Warn near the limit. When attendance falls below a required component threshold, issue DZ with zero points and block the make-up. Do not overwrite exam marks to express an attendance outcome.

### D09 · Graduation and documents · Q57–58

All graduation conditions must hold for the same active program membership — at least 240 earned ECTS, CGPA at least 2.00, every required course passed, every elective pool satisfied, no ongoing courses and no unresolved grade-correction requests. Show individual deficits. Automatic candidacy places the student in the review queue. Only the Registrar can graduate the student.

Recheck eligibility at commit. Require a valid graduation term no earlier than admission or the last completed coursework. Preserve program, curriculum version and requirements, earned credits, CGPA, policy, transcript, issuing actor and time. A graduate can still log in through an active account. Changes after graduation leave that award intact.

| Document | Origin and visibility |
|---|---|
| Unofficial transcript | Immediate student download with complete attempt history |
| Official transcript | Student request, Registrar decision and immutable issued snapshot |
| Enrollment certificate | Self-service for active students |
| Class timetable and exam schedule | Personal downloadable schedules |

Transcripts include university, faculty, department, program, student identity, semester, course, both credits, letter, points, repeat indicator, semester GPA, CGPA, earned ECTS, academic status and graduation details. Label all generated documents as educational demos. Official documents carry a unique verification code and a QR link to the same verification result. Preserve the existing public verification workflow. Limit public responses to verification information.

### D10 · Authorization, communication and interface · Q8–9, Q18, Q44–45, Q59–62

| User context | Responsibility and dashboard | Boundary |
|---|---|---|
| Student | Own transcript, GPA, ECTS, graduation, calendar, exams, attendance alerts, graphs, basket and requests | Own records only |
| Instructor | Assigned sections, meetings, roster, gradebook, assessments, exams, attendance and class performance | Teaching assignments only |
| Academic Advisor | Assigned students' transcripts, performance, attendance, graduation and pending plans | Dated instructor assignment with no global student access |
| Registrar | Student records, advisor assignment, exceptional registration, corrections, candidates and documents | Official decisions with attribution |
| Administrator | Users, roles, faculty and department distribution, curricula, calendar, offerings, policy, university statistics, login history and audit | No direct academic grade changes or graduation authority |

Preserve the four base role names including **Registrar**. Advising is an additional, scoped Instructor responsibility. Combine permitted functions for a dual-role user while checking each action independently. Preserve the restricted application database identity, session revalidation, login controls, request protection and audit attribution. Enforce scope at both MVC and SQL boundaries.

Notify the relevant audience when scores publish, exams change, a basket is submitted or decided, attendance approaches a limit, correction requests arrive, documents become available or graduation eligibility is reached. Notify the advisor on submission and the student on return or approval. Notify both student and Registrar of graduation eligibility. Send notices after a successful change and avoid duplicates on retry. Instructors announce to their own sections. Administrators announce university-wide.

Retain the warm coffee, cream and copper palette, recognizable typography, light/dark modes and TR/EN controls. Treat the team's 75/25 direction as visual continuity with limited refinements to spacing, charts, tables, navigation, forms and mobile usability. Preserve readable focus and warning states. All dashboards use current database results and honest empty states. Keep the English label Registrar and the localized Turkish equivalent.

### D11 · Delivery of the application · Q2, Q6–7, Q11–12, Q63–64

- Retain a clean separation between database migrations, reference and demo data, web source, tests, lifecycle scripts and documentation. Supply an English setup guide, dependency versions, role examples, troubleshooting and Git exclusions. Keep local credentials, connection overrides, build output, backups, logs and private student details out of version control.
- Provide distinct Windows setup, launch and test entry points. Check SDK, runtime, SQL tooling, SQL instance and package availability. Preserve a non-demo path and restricted application account. Keep demo password assignment local. Never use the working database as a test target.
- Before upgrading, verify backup and recovery on a copy. Introduce versioned migrations, backfill safely, validate counts and links, then activate constraints. Report ambiguous faculty, curriculum, local-credit, ECTS, advisor, room or attendance mappings for resolution. Preserve history and legacy scales. Reruns must leave data and issued documents unchanged. Do not fabricate missing historical awards.
- Seed a repeatable fictional institution with 3–4 faculties, 6–8 departments, 6–8 programs, 40–60 instructors, 500–1,000 students, 200–300 catalog courses, five academic years, 3–5 buildings and 30–50 rooms. Include realistic credit variation, alternative electives, shared courses and enough seat capacity. Make the active calendar reproducible on the demonstration date.
- Provide documented personas for high achievement, failed work, pending graduation, graduation, retake, attendance risk, leave, advisor, instructor, Registrar and Administrator. Generate outcomes consistent with business rules. Keep actual group and student identities out of demo data.

## Testing Decisions

**Confirmed by the project owner.** Use the browser against the running MVC application and an isolated SQL Server database as the primary acceptance surface. Use targeted SQL checks for transactions, competing sessions, constraints, migration and evidence that the UI cannot expose reliably. Reuse existing test fixtures, role accounts, SQL result reporting and upgrade checks. Add repeatable browser journeys for the documented HTTP and Playwright scenarios, which the archive describes but does not supply as a runnable browser suite.

A good test sets a known term and controlled records, performs an authorized user action, and checks the visible outcome after reload or a second login. For a denial, verify the reason and that no unintended write occurred. For each privileged operation include a wrong-role or wrong-owner case. Check resulting records, balances and externally meaningful history. Avoid assertions about CSS classes, call counts, trigger names or internal query text.

### Acceptance matrix

Each row identifies its primary test surface. Run browser journeys in a reproducible demonstration term. Run destructive and concurrency cases only in a disposable database. A skipped case remains unverified.

| ID | Decision | Surface | Scenario and observable pass condition |
|---|---|---|---|
| AC01 | D01, D11 | SQL | Upgrade a populated v2 copy twice. Legacy transcript content, grade versions, prior awards, decisions and audit history survive. No duplicate memberships or invented historical grades appear. |
| AC02 | D02 | Browser | Assign a 2023 student and a 2026 student distinct curricula. Add a 2026 compulsory course. Only the 2026 checklist changes. |
| AC03 | D02 | SQL | Attempt concurrent active program memberships, overlapping advisor periods, a curriculum of another program and an enrollment before admission. Each invalid state is refused. |
| AC04 | D02, D09 | Browser | Complete two 6-ECTS electives from six choices in a 12-ECTS pool. The pool is satisfied. Repeating one course cannot satisfy the pool twice. |
| AC05 | D02, D10 | Browser | Reassign an advisor. The prior advisor loses access to the advisee, the new advisor gains it and Registrar history names both with dates. |
| AC06 | D03 | Browser | Register two weekly classes with overlapping times. Show a warning and allow advisor approval. Adjacent meetings with a shared endpoint produce no warning. |
| AC07 | D03 | SQL | Schedule two overlapping exams and then attempt to enroll a shared student. Reverse the action order. Both paths refuse the conflict and preserve prior bookings. |
| AC08 | D03 | SQL | Reject room double-booking, instructor double-booking and a 100-seat class assigned to a 30-seat room. Accept compatible instructors, locations and times. |
| AC09 | D04 | Browser | Test no CGPA, 1.79, 1.80, 2.49, 2.50, 2.99 and 3.00. The corresponding ceilings are 30, 30, 36, 36, 39, 39 and 45 ECTS. Accept the limit and reject an excess without a valid exception. |
| AC10 | D04 | Browser | A 12-ECTS load warns and is submittable. A failed earlier required course permits normal current choices but blocks an advanced course. At 3.00 with no such failure and all other criteria met the advanced course is eligible. |
| AC11 | D04, D07 | SQL | A BB followed by FF preserves prerequisite eligibility under all three policies. LATEST uses FF for CGPA. A missing second prerequisite still blocks registration. Cycles and self-links are rejected. |
| AC12 | D05 | Browser | Draft without an advisor, then assign one and submit. A draft holds no places. Submission holds one per item. Return with a reason releases all holds, notifies the student and permits revision. |
| AC13 | D05 | SQL | With 59 occupied places out of 60, race two submissions for the last place using independent connections. Exactly one succeeds. The losing basket has no partial holds, including its other requested sections. |
| AC14 | D05 | SQL | Race approval with expiry, then retry the winning decision. A seat is occupied once or released once. There is no duplicate enrollment, notification or conflicting decision. |
| AC15 | D05 | Browser | Approve a basket as the assigned advisor. New classes appear in the student's program and instructor rosters without a second approval. Another advisor cannot decide it. |
| AC16 | D05 | Browser | A Registrar can make an attributed date or load exception with a reason. The same route cannot override a prerequisite, full section, duplicate enrollment or exam conflict. |
| AC17 | D05 | SQL | Attempt a swap to a full section and simulate a late failure during a valid swap. The original place survives both. A successful retry changes only the intended enrollment and seat counts. |
| AC18 | D05, D08 | Browser | Drop in the permitted window and withdraw in the later one. The transcript omits the drop, displays W for withdrawal and excludes both from GPA. No subsequent attendance accrues. |
| AC19 | D06 | Browser | Create only a 40% midterm. Scoring is blocked, adding the remaining 60% final is permitted. Publish at 100%, save a draft score and verify it is invisible to the student until published. |
| AC20 | D06 | SQL | Test all score boundaries and all grade bands under the new scheme. At 34.99 the default final threshold fails. At 35.00 the threshold passes, with the weighted grade still applied. A project-only offering skips the threshold. |
| AC21 | D06 | Browser | With 70 at 40% and final 25 at 60%, show 43. A make-up of 80 changes the weighted score to 76 and the letter to CB. Show both exam marks. A skipped make-up keeps 43. A recorded zero gives 28. |
| AC22 | D06 | Browser | A missing mark or unresolved make-up blocks the affected final grade. A remaining Registered enrollment blocks Finished. Resolve the missing work, finalize and then finish the section. |
| AC23 | D06, D09 | SQL | Approve a correction and verify one current grade plus intact prior versions. A forced failure preserves the old current grade. A rejected request leaves its grade unchanged. Previously issued content remains fixed. |
| AC24 | D07 | SQL | Two completed courses with 3 and 1 local credits, 6 ECTS each, and AA and CC yield GPA 3.50 and 12 ECTS. Changing catalog credits cannot change this result. An empty term has no calculated GPA. |
| AC25 | D07 | SQL | At CGPA 1.99 a DD does not pass. At 2.00 it does. The letter stays DD and contributes 1.00 in both cases. Repeat for DC at 1.50 and check FD contributes 0.50 despite failing. |
| AC26 | D07 | Browser | For equal-credit FF, BB, CC attempts in successive terms, LATEST gives 2.00, BEST 3.00 and ALL 1.67 for this course alone. Show all attempts, keep prior term GPAs and award ECTS once. |
| AC27 | D07 | Browser | With 250 quality points over 100 local credits, repeat a 3-credit FF under LATEST. For target 2.60 show a required mean of 3.3333, name the attainable grade boundary and avoid promising an exact letter worth 3.3333. |
| AC28 | D08 | SQL | With 10 eligible hours per component, 7 theory and 8 lab hours attended meet both minima. Reduce either component below its threshold and confirm DZ with no make-up once the attendance record is complete. |
| AC29 | D08 | Browser | Exclude cancelled, future, pre-enrollment and post-withdrawal meetings. Show a missing mark as incomplete. Record an excused absence and check the configured treatment. |
| AC30 | D09 | Browser | At 240 ECTS and 2.00 CGPA, independently introduce a missing required course, an elective deficit, an in-progress enrollment, a pending correction and an inactive status. Each blocks candidacy and names the reason. |
| AC31 | D09 | SQL | With all conditions satisfied, allow one Registrar graduation. Reject a duplicate, an earlier-than-completion graduation term and graduation by an Administrator. Later catalog or policy changes leave the award intact. |
| AC32 | D09 | Browser | Download personal schedules, unofficial transcript and active-student certificate. Request and issue an official transcript. QR and code return the same limited verification. An unknown code reveals no student data. |
| AC33 | D10 | Browser | Visit another student's record and an unassigned offering. Access is refused. An advisor cannot modify an advisee's grades through advising. An Administrator cannot issue a grade. |
| AC34 | D10 | Browser | Publish a section announcement and a university notice. Only eligible audiences see each. Verify event notifications appear once and failed transactions produce none. |
| AC35 | D10 | Browser | Verify all role dashboards with populated and empty data, TR/EN, light/dark and a 390-pixel viewport. Compare displayed metrics against controlled records. No inaccessible primary action or untranslated interface label remains. |
| AC36 | D11 | Windows + SQL | From a clean checkout verify setup, start, login and isolated tests. Repeat without demo data. Verify the working database is unchanged by testing, restore a backup on a separate copy and check no local secrets are tracked. |
| AC37 | D11 | SQL | Count the seeded population and verify the specified ranges, required personas, usable seats and real elective alternatives. Fixed seed and term yield the same scenarios on a fresh build. |
| AC38 | D02, D05 | Browser | Change program and place a student on leave. Retain the earlier attempts and reasons. The inactive membership cannot obtain a new ordinary registration. |
| AC39 | D03, D05 | Browser | Set a semester window and a narrower section override. Catalog, submission and add/drop honor the effective dates. Reject a stale plan without creating partial enrollments. |
| AC40 | D01, D10 | Browser | Withdraw an account role or close the account and revalidate the signed-in session. The removed permission ceases to work. The student's historical data remains intact. |

### Regression policy

The archive supplies 134 original SQL cases, 124 v2 cases and five upgrade checks. Their presence has been inspected. The prior maintainer's reported passes are not independent v3 evidence. Keep an unchanged baseline run against its intended schema and fixtures. Run the v3 expectations separately. Record the old case, decision, replacement assertion and result for each intentional change.

| Existing evidence | v3 treatment |
|---|---|
| T27–T32 covering the prerequisite graph | Retain course-level links, permissions and cycle rejection. Add multi-row and concurrent changes. |
| T73–T74 on freezing and total weight | Keep protection after scoring. Add AC19 to cover the earlier incomplete-plan dead end. |
| V24, V56, V66, V71, V88 on student timetable overlap | Replace blocking or universal no-overlap assumptions with warnings for classes. Keep instructor, room and exam conflicts blocking. |
| V107–V114 on repeats | Separate GPA, ECTS and eligibility assertions. V109's failed-retake prerequisite denial changes under Q38. Keep immutable graduation evidence. |
| T12–T14 on attendance | Retain historical session-based results for legacy fixtures. Test duration and component thresholds on v3 offerings. |
| V78–V80 and V84 on official records | Retain frozen transcript content and chronology protections. Extend to certificates, codes and curriculum snapshots. |
| Legacy per-course Registrar approvals, fixed load caps and old grading scale | Keep baseline evidence. Add v3 coverage for advisor packages, CGPA ceilings and scheme-specific grading. |

For each verification run retain environment and schema versions, scenario seed and date, pass/fail/skip totals, reproducible failures and the reason for each intentional expectation change. Require critical journeys, negative permissions, migration and competing-session tests to pass before describing v3 as verified. Compare representative registration, transcript and graduation queries at the requested demo scale before making performance claims.

## Out of Scope

- Any edit to the submitted Phase 1 report. The combined report, narrated slides, narrated demonstration video and submission archive belong to a later delivery discussion.
- Dual majors, minors, non-bachelor programs, simultaneous active primary programs, equivalency, transfer-credit recognition and exemption processing. Retaining a transfer status and history is in scope.
- Curriculum-specific prerequisites, minimum letter requirements above a pass, OR prerequisite groups, relative grading, mandatory failed-course priority, waitlists and a second routine Registrar approval.
- Email, SMS, private messaging, real student records, official affiliation, production certification and compliance claims about an actual university.
- Replacing the technology stack, redesigning the interface from scratch, publishing a repository or pushing changes without a separate instruction. This specification does not create implementation tickets or modify application code.

## Further Notes

### Proposed defaults for unresolved cases

These suggestions keep implementation work explicit. They are separate from the 64 decisions. They should be reviewed when the corresponding work is planned.

| Ref | Case | Proposed default and consequence |
|---|---|---|
| P1 | Reservation duration and calendar boundaries | Use configurable expiry, initially 24 hours capped at the decision deadline. Show expiry in Europe/Istanbul time, store instants consistently and use inclusive starts with exclusive ends. Do not consume a seat after expiry. |
| P2 | A failed retake after an earlier pass | Preserve v2's policy-based ECTS treatment unless changed. For BB then FF, LATEST awards no current ECTS while BEST and ALL award the course once. All three preserve prerequisite eligibility through the BB. |
| P3 | Threshold failure with an otherwise passing score | Keep the computed score visible and record a separate failed-threshold outcome. Proposed letter FF until a qualifying make-up. Evaluate eligibility on the effective exam mark. Do not rewrite historical grade bands to express an override. |
| P4 | Late, excused, incomplete and near-limit attendance | Keep Late as present and use the existing excused-absence flag. Warn at 80% of the allowed absence duration. Hold finalization if eligible held sessions have missing records. Flag zero delivered hours for review. |
| P5 | Conditional passes and elective allocation | Evaluate DC/DD against current CGPA when checking live prerequisites. Keep a completed approval as history if CGPA later changes. Prefer a deterministic group allocation that meets all attainable group minima without duplicate credit. |
| P6 | Earlier data and unresolved mappings | Preserve original numeric and attendance semantics for legacy offerings until a verified mapping exists. Provide an exception report for missing credit pairs, intake versions and historical participation boundaries. Never silently copy one legacy credit into both fields. |
| P7 | New approval states and published score edits | Keep a single pending package per membership and term. Route replacement of already published marks through the correction history. Finalized changes always require Registrar approval. |
| P8 | Academic comparison precision | Compare two-decimal displayed CGPA with academic thresholds using the same decimal rounding policy on every screen and SQL path. Keep unrounded intermediate totals. |

### Decision coverage and delivery order

| Conversation decisions | Where to verify |
|---|---|
| Q1–12 | D01, D10, D11 and Out of Scope |
| Q13–23 | D02, D04 and Out of Scope |
| Q24–27 | D01, D03 |
| Q28–39 | D04, D05, D07 |
| Q40–46 | D03, D05, D08, D10 |
| Q47–56 | D06, D07, D08 |
| Q57–64 | D09, D10, D11 |

Establish the Windows baseline first. Migrate identity, membership, curriculum, credits and calendar before changing registration. Build academic outcomes before graduation and document issuance. Integrate the relevant web screens and regression checks with each change. Finish with scaled demo data, recovery rehearsal and a clean-checkout run. Keep a working version available throughout.

The baseline archive SHA-256 is `e55a99aa28a1655a257ebea9d6c63d766ec8eee841d7e1414d953a0f6fbee0ff`. Initial environment inspection found .NET 8 runtime and SDK 9, no discoverable sqlcmd, a blocked NuGet restore and an unsuccessful attempt to create an isolated LocalDB instance. Recheck those conditions before implementation. None establishes an application defect.
