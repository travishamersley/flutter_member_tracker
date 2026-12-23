# Dojo & Club Membership Tracker

Tracks club members, family groups, class sessions, attendance, belt gradings, consent waivers, and pay-per-lesson balances for a martial arts club.

## Language

**Club**:
An isolated tenant organization (dojo) identified by a unique `slug` and shareable `join_code`, owning its own members, family groups, class sessions, attendance, transactions, gradings, price rules, consent waiver template, and per-club role assignments.
_Avoid_: Tenant, workspace, org, site

**Club Snapshot**:
The complete domain state of the club at a point in time: members, transactions, attendance records, class sessions, grade levels, student grades, price rules, and the active consent waiver template.
_Avoid_: Database dump, raw data map, storage payload

**Member**:
A student enrolled in the club, holding personal contact details, medical history, optional family group membership, and signed consent waiver status.
_Avoid_: User, client, customer, account

**Family Group**:
A linked group of members whose class fees, grading fees, and payments pool into a single shared balance.
_Avoid_: Household, account group

**Class Session**:
A scheduled or active training class (regular or grading) at a specific date and time against which member attendance and fees are recorded.
_Avoid_: Lesson, event, course

**Class Attendance**:
A record that a specific member checked into a class session.
_Avoid_: Check-in log, roll entry

**Price Rule**:
A per-class fee amount that takes effect from a specified date forward.
_Avoid_: Rate tier, tariff, pricing plan

**Transaction**:
A dated financial credit (payment) or debit (class fee, grading fee) recorded against a member.
_Avoid_: Invoice, order, ledger line

**Grade Level**:
A belt rank in the club's curriculum and its required list of techniques.
_Avoid_: Belt tier, skill level

**Student Grade**:
A completed grading evaluation awarding a grade level to a member on a specific date, with notes, areas of improvement, and per-technique ratings.
_Avoid_: Promotion record, belt test result

**Consent Waiver**:
The liability release agreement template configured by the club and captured as an immutable signed record (agreement text, signee, date, signature, and photo) when a member or legal guardian signs.
_Avoid_: Terms of service, contract

**User Account**:
An authenticated identity used to sign into the application, holding one or more assigned roles per club and linked many-to-many with the members whose records it may access within each club.
_Avoid_: Login, profile, member account

**Role**:
A named authority level assigned to a user account within a club (initially `Admin` and `Member`) that governs which club operations and member records the account can view or modify.
_Avoid_: Permission flag, user type, access tier


