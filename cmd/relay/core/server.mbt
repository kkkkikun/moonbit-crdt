///|
/// # Relay server (S2-2)
///
/// A WebSocket endpoint at `/ws` that runs the room registry of
/// `docs/RELAY_RFC.md`.  Each connection waits for one `join`, then forwards
/// `send` frames; the `body` of a frame is opaque and is never parsed,
/// merged or persisted.  The registry lives in memory only: a relay restart
/// loses nothing but connections, and clients resync through the existing
/// `moonboard-sync-*` fallback.
///
/// Liveness (RFC §5): a connection idle for 30 s is pinged, and a ping that
/// gets no pong within 10 s closes the connection.

///|
const IDLE_PING_MS : Int32 = 30_000

///|
const PONG_WAIT_MS : Int32 = 10_000

///|
const MAX_FRAMES_PER_SECOND : Int = 20

///|
/// One member's slot in the room: the connection, the id that lets a
/// replaced connection remove only its own entry, and the lock that keeps
/// sends on that connection one at a time.
priv struct Recipient {
  id : Int
  conn : @websocket.Conn
  // `@websocket.Conn::send_text` must not overlap with another `send_text`
  // on the same connection: the second `start_message` aborts the process
  // ("cannot start a new message before the last message end").  The relay
  // runs one task per connection and any task can forward a frame to any
  // member — H12: three members answering the same requester did exactly
  // that — so every write to a connection holds its lock.
  lock : @async.Mutex
}

///|
/// (room, peer) -> its slot.  The id lets a replaced connection remove only
/// its own entry.
type SenderMap = Ref[Map[(String, String), Recipient]]

///|
fn next_id(counter : Ref[Int]) -> Int {
  counter.val = counter.val + 1
  counter.val
}

///|
/// Sends one frame on `conn` once no other send is in progress on it.
async fn send_locked(conn : @websocket.Conn, lock : @async.Mutex, frame : String) -> Unit {
  lock.acquire()
  defer lock.release()
  let _ = try {
    conn.send_text(frame)
  } catch {
    _ => ()
  }
}

///|
async fn send_frame(senders : SenderMap, room : String, peer : String, frame : String) -> Unit {
  match senders.val.get((room, peer)) {
    Some(recipient) => send_locked(recipient.conn, recipient.lock, frame)
    None => ()
  }
}

///|
fn drop_sender(senders : SenderMap, room : String, peer : String, id : Int) -> Unit {
  match senders.val.get((room, peer)) {
    Some(recipient) => if recipient.id == id {
      senders.val.remove((room, peer))
    }
    None => ()
  }
}

///|
/// Drops entries older than one second.  Returns the pruned window so the
/// caller can rebind its per-connection array.
fn rate_pruned(times : Array[UInt64], now : UInt64) -> Array[UInt64] {
  let cutoff = now - 1000
  let kept = []
  for t in times.iter() {
    if t >= cutoff {
      kept.push(t)
    }
  }
  kept
}

///|
/// Blocks until the server is closed externally.  `run_forever` handles
/// each connection in its own task, so `relay` and `senders` are shared
/// across tasks (native target runs a single-threaded event loop).
pub async fn serve_with(server : @http.Server, relay : Relay) -> Unit {
  let senders : SenderMap = Ref(Map([]))
  let counter : Ref[Int] = Ref(0)
  server.run_forever((request, conn) => {
    guard request.path == "/ws" else {
      conn.send_response(404, "NotFound")
      return
    }
    let ws = try {
      @websocket.Conn::from_http_server(request, conn)
    } catch {
      _ => return
    }
    // No connection id is allocated before a successful join, so a socket
    // that only probes the handshake never touches the registry.
    let my_id : Ref[Int] = Ref(0)
    let joined : Ref[(String, String)?] = Ref(None)
    let my_lock = @async.Mutex()
    defer {
      match joined.val {
        Some((room, peer)) => {
          relay.leave(room, peer, my_id.val)
          drop_sender(senders, room, peer, my_id.val)
        }
        None => ()
      }
      ws.close()
    }
    let mut rate_times : Array[UInt64] = []
    for ;; {
      let received = @async.with_timeout_opt(
        IDLE_PING_MS,
        () => ws.recv(),
      )
      let msg = match received {
        None => {
          let pong = @async.with_timeout_opt(PONG_WAIT_MS, () => ws.ping())
          if pong is None {
            return
          }
          continue
        }
        Some(m) => m
      }
      let text = try {
        msg.text.read_all()
      } catch {
        _ => return
      }
      let now = @env.now()
      let pruned = rate_pruned(rate_times, now)
      if pruned.length() >= MAX_FRAMES_PER_SECOND {
        send_locked(ws, my_lock, encode_error("rate-limited"))
        return
      }
      pruned.push(now)
      rate_times = pruned
      let frame = decode_frame(text)
      match joined.val {
        None => match frame {
          Decoded(Frame::Join(room=room, peer=peer, auth=auth)) => {
            let id = next_id(counter)
            let effects = relay.handle_join(room, peer, auth, id)
            match effects.close_sender {
              Some(reply) => {
                send_locked(ws, my_lock, reply)
                return
              }
              None => ()
            }
            // Replacement first: the old socket gets its farewell while the
            // senders map still points at it, then the new one takes over.
            for (old_peer, farewell) in effects.replaced.iter() {
              match senders.val.get((room, old_peer)) {
                Some(old_recipient) => {
                  send_locked(old_recipient.conn, old_recipient.lock, farewell)
                  old_recipient.conn.close()
                }
                None => ()
              }
            }
            senders.val.set((room, peer), Recipient::{ id, conn: ws, lock: my_lock })
            my_id.val = id
            joined.val = Some((room, peer))
            match effects.reply {
              Some(reply) => send_locked(ws, my_lock, reply)
              None => ()
            }
          }
          Decoded(_) | Empty => {
            send_locked(ws, my_lock, encode_error("not-joined"))
            return
          }
          BadVersion => {
            send_locked(ws, my_lock, encode_error("bad-version"))
            return
          }
          BadFrame => {
            send_locked(ws, my_lock, encode_error("bad-frame"))
            return
          }
        }
        Some((room, peer)) => match frame {
          Decoded(Frame::Send(to=to, body=body)) => {
            let effects = relay.handle_send(room, peer, to, body)
            for (target, frame) in effects.deliveries.iter() {
              send_frame(senders, room, target, frame)
            }
            match effects.broadcast {
              Some(frame) => {
                // The targets are taken before the first await: forwarding
                // suspends, and the room may change meanwhile.
                let targets = []
                for (entry, _) in senders.val.iter() {
                  let (entry_room, entry_peer) = entry
                  if entry_room == room && entry_peer != peer {
                    targets.push(entry_peer)
                  }
                }
                for target in targets.iter() {
                  send_frame(senders, room, target, frame)
                }
              }
              None => ()
            }
            match effects.close_sender {
              Some(reply) => {
                send_locked(ws, my_lock, reply)
                return
              }
              None => ()
            }
          }
          Decoded(Frame::Bye) => {
            let _ = relay.handle_bye(room, peer, my_id.val)
            return
          }
          Decoded(_) => {
            send_locked(ws, my_lock, encode_error("bad-frame"))
            return
          }
          BadFrame => {
            send_locked(ws, my_lock, encode_error("bad-frame"))
            return
          }
          BadVersion => {
            send_locked(ws, my_lock, encode_error("bad-version"))
            return
          }
          Empty => continue
        }
      }
    }
  })
}
