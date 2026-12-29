// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/**
Who may change the cartridge: whoever knows the code printed on it.

The code itself is never sent. For every connection the cartridge makes up a
  random challenge, and the app signs each command with the code and that
  challenge. So listening to one connection does not help with the next, and
  a recorded command cannot be sent again.

This is not the PIN pairing of Bluetooth on purpose: that one is only secure
  if the PIN is a new one every time. Who records a single pairing with a
  fixed PIN can calculate the PIN.

A command is signed as the first $TAG-SIZE bytes of the HMAC-SHA-256, with
  the twelve characters of the code as key, over: challenge, counter (4
  bytes, low first), command.
*/

import crypto
import crypto.hmac show hmac-sha256
import io show LITTLE-ENDIAN

import .store

CHALLENGE-SIZE ::= 16
TAG-SIZE ::= 16
/** The first byte of a signed command; no command has this number. */
SIGNED ::= 0
SIGNED-HEADER-SIZE ::= 1 + 4 + TAG-SIZE

/** The code of a cartridge. */
class AccessCode:
  /** No I, L, O and U: they are misread, or make words. */
  static ALPHABET ::= "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
  /** Twelve characters of 5 bits: far too many to try, even on a recording. */
  static LENGTH ::= 12
  static KEY_ ::= "access-code"

  /** The characters without dashes. */
  characters/string

  constructor .characters:
    if characters.size != LENGTH: throw "INVALID_ARGUMENT"
    characters.do: if not ALPHABET.contains (string.from-rune it): throw "INVALID_ARGUMENT"

  /** Makes a code out of random numbers. */
  constructor.from-random bytes/ByteArray:
    if bytes.size != LENGTH: throw "INVALID_ARGUMENT"
    text := ""
    bytes.do: text += string.from-rune ALPHABET[it & 31]
    characters = text

  /**
  The code of this cartridge, from $records. The first call makes one up.

  Bluetooth must be on for that call: only then are the random numbers of the
    ESP32 really random.
  */
  constructor.load records/Records:
    stored := records.get KEY_
    if stored is string: return AccessCode stored
    code := AccessCode.from-random (crypto.random --size=LENGTH)
    records.set KEY_ code.characters
    return code

  /** As it is printed: `K7QF-9M2X-P4TD`. */
  stringify -> string:
    return "$characters[0..4]-$characters[4..8]-$characters[8..]"

  tag --challenge/ByteArray --counter/int command/ByteArray -> ByteArray:
    number := ByteArray 4
    LITTLE-ENDIAN.put-uint32 number 0 counter
    return (hmac-sha256 --key=characters challenge + number + command)[..TAG-SIZE]

/** One connection, as far as the code is concerned. */
class AccessSession:
  code_/AccessCode
  challenge/ByteArray
  /** The number of the last command that was accepted. */
  counter/int := 0

  constructor .code_ --.challenge=(crypto.random --size=CHALLENGE-SIZE):

  /** What the app reads: the challenge and the counter (4 bytes, low first). */
  to-byte-array -> ByteArray:
    number := ByteArray 4
    LITTLE-ENDIAN.put-uint32 number 0 counter
    return challenge + number

  /**
  Whether $frame is a command signed with the code, for this connection, and
    newer than those accepted before.
  */
  is-valid frame/ByteArray -> bool:
    if frame.size <= SIGNED-HEADER-SIZE or frame[0] != SIGNED: return false
    number := LITTLE-ENDIAN.uint32 frame 1
    if number <= counter: return false
    expected := code_.tag --challenge=challenge --counter=number frame[SIGNED-HEADER-SIZE..]
    // Look at all bytes, so that the time does not tell how many were right.
    difference := 0
    TAG-SIZE.repeat: difference |= expected[it] ^ frame[5 + it]
    return difference == 0

  /** The command in $frame, or null if it is not valid. A frame opens once. */
  open frame/ByteArray -> ByteArray?:
    if not is-valid frame: return null
    counter = LITTLE-ENDIAN.uint32 frame 1
    return frame[SIGNED-HEADER-SIZE..].copy
