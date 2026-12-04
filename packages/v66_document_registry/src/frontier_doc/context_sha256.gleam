// Pure-Gleam variable-length SHA-256 over UTF-8 strings (dual-target BEAM + JavaScript, zero FFI).
// Uses unsigned 32-bit masking so bitwise ops stay identical across BEAM arbitrary-precision ints and JS 32-bit bitwise ops.

import gleam/bit_array
import gleam/int
import gleam/list

const mask32 = 4294967295

pub fn sha256_utf8_hex(input: String) -> String {
  let raw = bit_array.from_string(input)
  let bytes = bit_array_to_bytes(raw, [])
  let padded = pad_message(bytes)
  let blocks = chunk_bytes(padded, 64, [])
  let init_state = #(
    1779033703,
    3144134277,
    1013904242,
    2773480762,
    1359893119,
    2600822924,
    528734635,
    1541459225,
  )
  let #(h0, h1, h2, h3, h4, h5, h6, h7) =
    list.fold(blocks, init_state, fn(st, blk) { compress_block(st, blk) })
  word_to_hex(h0)
  <> word_to_hex(h1)
  <> word_to_hex(h2)
  <> word_to_hex(h3)
  <> word_to_hex(h4)
  <> word_to_hex(h5)
  <> word_to_hex(h6)
  <> word_to_hex(h7)
}

fn bit_array_to_bytes(bits: BitArray, acc: List(Int)) -> List(Int) {
  case bits {
    <<b:8, rest:bits>> -> bit_array_to_bytes(rest, [b, ..acc])
    _ -> list.reverse(acc)
  }
}

fn pad_message(bytes: List(Int)) -> List(Int) {
  let bit_len = list.length(bytes) * 8
  let with_one = list.append(bytes, [128])
  let rem = int.modulo(list.length(with_one), 64)
  let rem_val = case rem {
    Ok(v) -> v
    Error(Nil) -> 0
  }
  let zero_count = case rem_val <= 56 {
    True -> 56 - rem_val
    False -> 64 - rem_val + 56
  }
  let zeros = repeat_int(0, zero_count, [])
  let len_bytes = [
    0,
    0,
    0,
    0,
    int.bitwise_and(int.bitwise_shift_right(bit_len, 24), 255),
    int.bitwise_and(int.bitwise_shift_right(bit_len, 16), 255),
    int.bitwise_and(int.bitwise_shift_right(bit_len, 8), 255),
    int.bitwise_and(bit_len, 255),
  ]
  list.flatten([with_one, zeros, len_bytes])
}

fn repeat_int(val: Int, count: Int, acc: List(Int)) -> List(Int) {
  case count <= 0 {
    True -> acc
    False -> repeat_int(val, count - 1, [val, ..acc])
  }
}

fn chunk_bytes(bytes: List(Int), size: Int, acc: List(List(Int))) -> List(List(Int)) {
  case bytes {
    [] -> list.reverse(acc)
    _ -> {
      let #(chunk, rest) = list.split(bytes, size)
      chunk_bytes(rest, size, [chunk, ..acc])
    }
  }
}

fn u32(x: Int) -> Int {
  int.bitwise_and(x, mask32)
}

fn add32(a: Int, b: Int) -> Int {
  u32(a + b)
}

fn rotr(x: Int, n: Int) -> Int {
  let ux = u32(x)
  let right = int.bitwise_and(int.bitwise_shift_right(ux, n), int.bitwise_shift_right(mask32, n))
  let left = u32(int.bitwise_shift_left(ux, 32 - n))
  u32(int.bitwise_or(right, left))
}

fn shr(x: Int, n: Int) -> Int {
  let ux = u32(x)
  int.bitwise_and(int.bitwise_shift_right(ux, n), int.bitwise_shift_right(mask32, n))
}

fn words_from_block(bytes: List(Int), acc: List(Int)) -> List(Int) {
  case bytes {
    [b0, b1, b2, b3, ..rest] -> {
      let w =
        u32(
          int.bitwise_or(
            int.bitwise_or(int.bitwise_shift_left(b0, 24), int.bitwise_shift_left(b1, 16)),
            int.bitwise_or(int.bitwise_shift_left(b2, 8), b3),
          ),
        )
      words_from_block(rest, [w, ..acc])
    }
    _ -> list.reverse(acc)
  }
}

fn nth(xs: List(Int), idx: Int) -> Int {
  case xs {
    [] -> 0
    [head, ..tail] ->
      case idx == 0 {
        True -> head
        False -> nth(tail, idx - 1)
      }
  }
}

fn expand_schedule(w_rev: List(Int), count: Int) -> List(Int) {
  case count >= 64 {
    True -> list.reverse(w_rev)
    False -> {
      let w15 = nth(w_rev, 14)
      let w2 = nth(w_rev, 1)
      let w16 = nth(w_rev, 15)
      let w7 = nth(w_rev, 6)
      let s0 = u32(int.bitwise_exclusive_or(int.bitwise_exclusive_or(rotr(w15, 7), rotr(w15, 18)), shr(w15, 3)))
      let s1 = u32(int.bitwise_exclusive_or(int.bitwise_exclusive_or(rotr(w2, 17), rotr(w2, 19)), shr(w2, 10)))
      let next_w = add32(add32(add32(w16, s0), w7), s1)
      expand_schedule([next_w, ..w_rev], count + 1)
    }
  }
}

fn round_constants() -> List(Int) {
  [
    1116352408,
    1899447441,
    3049323471,
    3921009573,
    961987163,
    1508970993,
    2453635748,
    2870763221,
    3624381080,
    310598401,
    607225278,
    1426881987,
    1925078388,
    2162078206,
    2614888103,
    3248222580,
    3835390401,
    4022224774,
    264347078,
    604807628,
    770255983,
    1249150122,
    1555081692,
    1996064986,
    2554220882,
    2821834349,
    2952996808,
    3210313671,
    3336571891,
    3584528711,
    113926993,
    338241895,
    666307205,
    773529912,
    1294757372,
    1396182291,
    1695183700,
    1986661051,
    2177026350,
    2456956037,
    2730485921,
    2820302411,
    3259730800,
    3345764771,
    3516065817,
    3600352804,
    4094571909,
    275423344,
    430227734,
    506948616,
    659060556,
    883997877,
    958139571,
    1322822218,
    1537002063,
    1747873779,
    1955562222,
    2024104815,
    2227730452,
    2361852424,
    2428436474,
    2756734187,
    3204031479,
    3329325298
  ]
}

fn compress_block(
  state: #(Int, Int, Int, Int, Int, Int, Int, Int),
  block: List(Int),
) -> #(Int, Int, Int, Int, Int, Int, Int, Int) {
  let #(h0, h1, h2, h3, h4, h5, h6, h7) = state
  let w16 = words_from_block(block, [])
  let w64 = expand_schedule(list.reverse(w16), 16)
  let pairs = list.zip(w64, round_constants())
  let #(a, b, c, d, e, f, g, h) =
    list.fold(pairs, state, fn(acc, pair) {
      let #(a, b, c, d, e, f, g, h) = acc
      let #(wt, kt) = pair
      let s1 = u32(int.bitwise_exclusive_or(int.bitwise_exclusive_or(rotr(e, 6), rotr(e, 11)), rotr(e, 25)))
      let ch = u32(int.bitwise_exclusive_or(int.bitwise_and(e, f), int.bitwise_and(int.bitwise_not(e), g)))
      let temp1 = add32(add32(add32(add32(h, s1), ch), kt), wt)
      let s0 = u32(int.bitwise_exclusive_or(int.bitwise_exclusive_or(rotr(a, 2), rotr(a, 13)), rotr(a, 22)))
      let maj = u32(int.bitwise_exclusive_or(int.bitwise_exclusive_or(int.bitwise_and(a, b), int.bitwise_and(a, c)), int.bitwise_and(b, c)))
      let temp2 = add32(s0, maj)
      #(add32(temp1, temp2), a, b, c, add32(d, temp1), e, f, g)
    })
  #(
    add32(h0, a),
    add32(h1, b),
    add32(h2, c),
    add32(h3, d),
    add32(h4, e),
    add32(h5, f),
    add32(h6, g),
    add32(h7, h),
  )
}

fn word_to_hex(w: Int) -> String {
  let uw = u32(w)
  nibble(shr(uw, 28))
  <> nibble(int.bitwise_and(shr(uw, 24), 15))
  <> nibble(int.bitwise_and(shr(uw, 20), 15))
  <> nibble(int.bitwise_and(shr(uw, 16), 15))
  <> nibble(int.bitwise_and(shr(uw, 12), 15))
  <> nibble(int.bitwise_and(shr(uw, 8), 15))
  <> nibble(int.bitwise_and(shr(uw, 4), 15))
  <> nibble(int.bitwise_and(uw, 15))
}

fn nibble(n: Int) -> String {
  case n {
    0 -> "0"
    1 -> "1"
    2 -> "2"
    3 -> "3"
    4 -> "4"
    5 -> "5"
    6 -> "6"
    7 -> "7"
    8 -> "8"
    9 -> "9"
    10 -> "a"
    11 -> "b"
    12 -> "c"
    13 -> "d"
    14 -> "e"
    _ -> "f"
  }
}
