///|
/// Client -> relay frame encoders for the CLI adapter (S2-3, Issue #12).
///
/// The wire format is docs/RELAY_RFC.md §3.  The relay parses these frames
/// with `@relaycore.decode_frame`, so the tests round-trip through it: what
/// the CLI encodes is exactly what the relay (and the browser adapter)
/// decodes.

///|
pub fn encode_join(room : String, peer : String, auth : String) -> String {
  "moonbit-crdt-relay-v1\njoin \{room} \{peer} \{auth}\nend\n"
}

///|
/// `to = None` is a broadcast, `Some(peer)` a targeted frame.  `body` is the
/// already-escaped single-line payload (docs/RELAY_RFC.md §3).
pub fn encode_send(body : String, to~ : String?) -> String {
  let head = match to {
    Some(target) => "send \{target}"
    None => "send"
  }
  "moonbit-crdt-relay-v1\n\{head}\nbody \{body}\nend\n"
}

///|
pub fn encode_bye() -> String {
  "moonbit-crdt-relay-v1\nbye\nend\n"
}
