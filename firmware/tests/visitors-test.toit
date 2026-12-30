// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import expect show *

import ..src.visitors

at seconds/int -> Duration: return Duration --s=seconds

main:
  visitors := Visitors
  expect-null (visitors.who-leaves --now=(at 0))

  // As long as a place is free, everybody may stay.
  visitors.add "a" --now=(at 0)
  expect-null (visitors.who-leaves --now=(at 1000))

  // The oldest leaves, but not before it had time to type the code.
  visitors.add "b" --now=(at 1000)
  expect-equals "a" (visitors.who-leaves --now=(at 1000))
  visitors.remove "a"
  expect-null (visitors.who-leaves --now=(at 1001))
  visitors.add "c" --now=(at 1010)
  expect-null (visitors.who-leaves --now=(at 1059))
  expect-equals "b" (visitors.who-leaves --now=(at 1060))

  // Who knows the code stays.
  visitors.trust "b"
  expect-null (visitors.who-leaves --now=(at 1060))
  expect-equals "c" (visitors.who-leaves --now=(at 1070))
  visitors.trust "c"
  expect-null (visitors.who-leaves --now=(at 9999))
  print "ok"
