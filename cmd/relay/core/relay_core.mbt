///|
/// # Relay protocol core (S2-2, Issue #11)
///
/// The wire format and the room registry of `docs/RELAY_RFC.md`, kept free of
/// I/O so the routing rules can be unit-tested.  The relay only reads the
/// envelope (version, room, peer, target); the `body` of a frame is opaque
/// and is never parsed, merged or persisted.
///
/// Frames are line oriented, in the style of the sync protocol:
///
/// ```
/// moonbit-crdt-relay-v1
/// join <room> <peer> <auth>      (client -> relay)
/// send <to-peer>                 (client -> relay; absent = broadcast)
/// body <opaque payload>          (single line; may contain escaped text)
/// bye                            (client -> relay)
/// end
/// ```
///
/// ```
/// moonbit-crdt-relay-v1
/// ok                             (relay -> client)
/// error <reason>                 (relay -> client)
/// from <peer>                    (relay -> client; filled by the relay)
/// body <opaque payload>
/// end
/// ```

///|
pub const RELAY_HEADER : String = "moonbit-crdt-relay-v1"

///|
/// Both directions share one frame type: `Join` / `Send` / `Bye` travel
/// client -> relay, `Ok` / `Error` / `From` travel relay -> client.
pub enum Frame {
  Join(room~ : String, peer~ : String, auth~ : String)
  Send(to~ : String?, body~ : String)
  From(from~ : String, body~ : String)
  Ack
  Error(reason~ : String)
  Bye
}

///|
/// A readable form for test diagnostics (`\{frame}` in failure messages).
pub impl Show for Frame with fn to_string(self) -> String {
  match self {
    Join(room=room, peer=peer, auth=auth) =>
      "Join(room=\{room}, peer=\{peer}, auth=\{auth})"
    Send(to=to, body=body) => match to {
      Some(target) => "Send(to=\{target}, body=\{body})"
      None => "Send(broadcast, body=\{body})"
    }
    From(from=from, body=body) => "From(from=\{from}, body=\{body})"
    Ack => "Ack"
    Error(reason=reason) => "Error(reason=\{reason})"
    Bye => "Bye"
  }
}

///|
pub enum DecodeResult {
  Decoded(Frame)
  BadFrame
  BadVersion
  Empty
}

///|
fn to_lines(text : String) -> Array[String] {
  let out = []
  for part in text.split("\n").iter() {
    out.push(part.to_owned())
  }
  out
}

///|
fn split_fields(line : String) -> Array[String] {
  let out = []
  for part in line.split(" ").iter() {
    out.push(part.to_owned())
  }
  out
}

///|
/// A `body` line carries the rest of the line verbatim; it is the only
/// field that may contain escaped payload text.
fn body_rest(line : String) -> String {
  line[5:].to_owned()
}

///|
#derive(Eq)
enum FrameKind {
  JoinK
  SendK
  FromK
  OkK
  ErrorK
  ByeK
}

///|
pub fn decode_frame(text : String) -> DecodeResult {
  let lines = to_lines(text)
  let mut i = 0
  while i < lines.length() && lines[i].length() == 0 {
    i = i + 1
  }
  if i >= lines.length() {
    return Empty
  }
  if lines[i] != RELAY_HEADER {
    if lines[i].has_prefix("moonbit-crdt-relay-v") {
      return BadVersion
    }
    return BadFrame
  }
  i = i + 1
  let mut room = ""
  let mut peer = ""
  let mut auth = ""
  let mut target : String? = None
  let mut from = ""
  let mut reason = ""
  let mut body : String? = None
  let mut kind : FrameKind? = None
  let mut saw_end = false
  while i < lines.length() {
    let line = lines[i]
    if line.length() == 0 {
      i = i + 1
      continue
    }
    let fields = split_fields(line)
    if fields.length() == 1 && fields[0] == "end" {
      saw_end = true
      i = i + 1
      break
    } else if fields.length() == 4 && fields[0] == "join" {
      if kind is Some(_) && kind != Some(FrameKind::JoinK) {
        return BadFrame
      }
      kind = Some(FrameKind::JoinK)
      room = fields[1]
      peer = fields[2]
      auth = fields[3]
    } else if fields.length() == 2 && fields[0] == "send" {
      if kind is Some(_) && kind != Some(FrameKind::SendK) {
        return BadFrame
      }
      kind = Some(FrameKind::SendK)
      target = Some(fields[1])
    } else if fields.length() == 1 && fields[0] == "send" {
      if kind is Some(_) && kind != Some(FrameKind::SendK) {
        return BadFrame
      }
      kind = Some(FrameKind::SendK)
      target = None
    } else if fields.length() == 2 && fields[0] == "from" {
      if kind is Some(_) && kind != Some(FrameKind::FromK) {
        return BadFrame
      }
      kind = Some(FrameKind::FromK)
      from = fields[1]
    } else if fields.length() == 1 && fields[0] == "ok" {
      if kind is Some(_) && kind != Some(FrameKind::OkK) {
        return BadFrame
      }
      kind = Some(FrameKind::OkK)
    } else if fields.length() == 2 && fields[0] == "error" {
      if kind is Some(_) && kind != Some(FrameKind::ErrorK) {
        return BadFrame
      }
      kind = Some(FrameKind::ErrorK)
      reason = fields[1]
    } else if fields.length() == 1 && fields[0] == "bye" {
      if kind is Some(_) && kind != Some(FrameKind::ByeK) {
        return BadFrame
      }
      kind = Some(FrameKind::ByeK)
    } else if line.has_prefix("body ") {
      match kind {
        Some(FrameKind::SendK) | Some(FrameKind::FromK) => body = Some(body_rest(line))
        _ => return BadFrame
      }
    } else {
      return BadFrame
    }
    i = i + 1
  }
  while i < lines.length() {
    if lines[i].length() != 0 {
      return BadFrame
    }
    i = i + 1
  }
  if !saw_end {
    return BadFrame
  }
  match kind {
    Some(FrameKind::JoinK) => {
      if room != "" && peer != "" {
        return Decoded(Join(room=room, peer=peer, auth=auth))
      }
      BadFrame
    }
    Some(FrameKind::SendK) => match body {
      Some(payload) => Decoded(Send(to=target, body=payload))
      None => BadFrame
    }
    Some(FrameKind::FromK) => {
      if from != "" {
        match body {
          Some(payload) => return Decoded(From(from=from, body=payload))
          None => return BadFrame
        }
      }
      BadFrame
    }
    Some(FrameKind::OkK) => Decoded(Ack)
    Some(FrameKind::ErrorK) => {
      if reason != "" {
        Decoded(Error(reason=reason))
      } else {
        BadFrame
      }
    }
    Some(FrameKind::ByeK) => Decoded(Bye)
    None => BadFrame
  }
}

///|
pub fn encode_ok() -> String {
  RELAY_HEADER + "\nok\nend\n"
}

///|
pub fn encode_error(reason : String) -> String {
  RELAY_HEADER + "\nerror " + reason + "\nend\n"
}

///|
/// The relay fills `from` itself: a client cannot impersonate another peer.
pub fn encode_delivery(from : String, body : String) -> String {
  RELAY_HEADER + "\nfrom " + from + "\nbody " + body + "\nend\n"
}

///|
/// Constant-time token comparison: every code unit pair is examined.
fn token_equal(expected : String, given : String) -> Bool {
  let a = expected.code_units()
  let b = given.code_units()
  let n = if a.length() > b.length() { a.length() } else { b.length() }
  let mut diff = 0
  let mut i = 0
  while i < n {
    let x = if i < a.length() { a[i] } else { 0 }
    let y = if i < b.length() { b[i] } else { 0 }
    if x != y {
      diff = diff + 1
    }
    i = i + 1
  }
  diff == 0
}

///|
/// Shared registry.  Members are stored as `(room, peer) -> connection id`,
/// so a connection that was replaced by a newer one cannot unregister the
/// replacement (RFC §2: one live connection per `(room, peer)`).
pub struct Relay {
  token : String?
  max_frame : Int
  max_members : Int
  rooms : Map[String, Map[String, Int]]
}

///|
pub fn Relay::new(token : String?, max_frame : Int, max_members : Int) -> Relay {
  Relay::{
    token: token,
    max_frame: max_frame,
    max_members: max_members,
    rooms: Map([]),
  }
}

///|
pub fn Relay::peer_known(self : Relay, room : String, peer : String) -> Bool {
  match self.rooms.get(room) {
    Some(members) => members.contains(peer)
    None => false
  }
}

///|
fn Relay::member_id(self : Relay, room : String, peer : String) -> Int? {
  match self.rooms.get(room) {
    Some(members) => members.get(peer)
    None => None
  }
}

///|
fn Relay::members_of(self : Relay, room : String) -> Array[String] {
  match self.rooms.get(room) {
    Some(members) => {
      let peers = []
      for (peer, _) in members.iter() {
        peers.push(peer)
      }
      peers
    }
    None => []
  }
}

///|
fn Relay::register(self : Relay, room : String, peer : String, id : Int) -> Unit {
  match self.rooms.get(room) {
    Some(members) => members.set(peer, id)
    None => {
      let members = Map([])
      members.set(peer, id)
      self.rooms.set(room, members)
    }
  }
}

///|
/// Removes the member only when the stored connection id matches: a replaced
/// connection must not evict its successor.
fn Relay::leave_if(self : Relay, room : String, peer : String, id : Int) -> Unit {
  match self.rooms.get(room) {
    Some(members) => match members.get(peer) {
      Some(owner) => {
        if owner == id {
          members.remove(peer)
          if members.length() == 0 {
            self.rooms.remove(room)
          }
        }
      }
      None => ()
    }
    None => ()
  }
}

///|
/// What a frame causes: frames to deliver, peers to replace, the reply to the
/// sender, and whether the sender's connection is closed.
pub struct Effects {
  mut reply : String?
  deliveries : Array[(String, String)]
  mut broadcast : String?
  replaced : Array[(String, String)]
  mut close_sender : String?
  just_close_sender : Bool
}

///|
fn Effects::none() -> Effects {
  Effects::{
    reply: None,
    deliveries: [],
    broadcast: None,
    replaced: [],
    close_sender: None,
    just_close_sender: false,
  }
}

///|
pub fn Relay::handle_join(
  self : Relay,
  room : String,
  peer : String,
  auth : String,
  id : Int,
) -> Effects {
  let effects = Effects::none()
  match self.token {
    Some(expected) => if !token_equal(expected, auth) {
      effects.close_sender = Some(encode_error("unauthorized"))
      return effects
    }
    None => ()
  }
  let existing = self.member_id(room, peer)
  if existing is None {
    let members = self.members_of(room)
    if members.length() >= self.max_members {
      effects.close_sender = Some(encode_error("room-full"))
      return effects
    }
  } else {
    effects.replaced.push((peer, encode_error("replaced")))
  }
  self.register(room, peer, id)
  effects.reply = Some(encode_ok())
  effects
}

///|
pub fn Relay::handle_send(
  self : Relay,
  room : String,
  peer : String,
  to : String?,
  body : String,
) -> Effects {
  let effects = Effects::none()
  if !self.peer_known(room, peer) {
    effects.close_sender = Some(encode_error("not-joined"))
    return effects
  }
  if body.length() > self.max_frame {
    effects.close_sender = Some(encode_error("too-large"))
    return effects
  }
  let frame = encode_delivery(peer, body)
  match to {
    Some(target) => {
      if target == peer {
        // No self-echo: a reply addressed to oneself is dropped.
        return effects
      }
      if self.peer_known(room, target) {
        effects.deliveries.push((target, frame))
      }
      // Unknown target: silently dropped; the sender re-broadcasts on the
      // next change or `Sync now`.
    }
    None => effects.broadcast = Some(frame)
  }
  effects
}

///|
pub fn Relay::handle_bye(self : Relay, room : String, peer : String, id : Int) -> Effects {
  self.leave_if(room, peer, id)
  Effects::{ ..Effects::none(), just_close_sender: true }
}

///|
/// A connection dropped without `bye` (socket error, close, ping timeout).
pub fn Relay::leave(self : Relay, room : String, peer : String, id : Int) -> Unit {
  self.leave_if(room, peer, id)
}
