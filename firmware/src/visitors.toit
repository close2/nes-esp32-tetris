// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
Who is connected, and who has to leave.

The ESP32 serves two connections at once. Anybody can connect, so without a
  rule two strangers who stay would keep the organizers out. Therefore, when
  all places are taken, somebody who has not shown the code has to leave
  after a while: the one who has been there longest.
*/
class Visitors:
  /** The number of connections Bluetooth serves at once. */
  static PLACES ::= 2
  /** Long enough to type the code. */
  static PATIENCE ::= Duration --s=60

  list_/List ::= []  // Of Visitor_, the oldest first.

  /** $connection can be any object. $now is a time since some fixed moment. */
  add connection --now/Duration -> none:
    list_.add (Visitor_ connection now)

  remove connection -> none:
    list_.filter --in-place: it.connection != connection

  /** Notes that $connection sent a command with a valid signature. */
  trust connection -> none:
    list_.do: if it.connection == connection: it.is-trusted = true

  /** The connection that has to leave now, or null. */
  who-leaves --now/Duration -> any:
    if list_.size < PLACES: return null
    list_.do: | visitor/Visitor_ |
      if not visitor.is-trusted and now - visitor.since >= PATIENCE: return visitor.connection
    return null

class Visitor_:
  connection/any
  since/Duration
  is-trusted/bool := false
  constructor .connection .since:
