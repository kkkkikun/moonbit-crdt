///|
/// # Relay executable (S2-2)
///
/// Usage:
///
/// ```text
/// RELAY_TOKEN=secret moon run cmd/relay             # 127.0.0.1:8090
/// RELAY_TOKEN=secret moon run cmd/relay -- 0.0.0.0:8090
/// ```
///
/// The token is a deployment-level shared secret (RFC §4).  Without
/// `RELAY_TOKEN` every join is admitted — for local development only.
/// TLS is terminated by a reverse proxy in front of the relay.
async fn main {
  let raw = @env.args()
  let mut addr = "127.0.0.1:8090"
  let mut i = 0
  while i < raw.length() {
    let arg = raw[i]
    if arg == "--addr" {
      if i + 1 < raw.length() {
        addr = raw[i + 1]
        i = i + 1
      }
    } else if arg.has_prefix("--") {
      println("unknown option: \{arg}")
      println("usage: moon run cmd/relay -- [--addr <host:port>]")
      return
    } else if i > 0 && !raw[i - 1].has_prefix("--") {
      // first plain argument after the program name is the address
      addr = arg
    }
    i = i + 1
  }
  let token = @env.get_env_var("RELAY_TOKEN")
  let server = @http.Server(@socket.Addr::parse(addr), reuse_addr=true)
  // Said once the port is bound: a bind that fails aborts on the line
  // above, and a log line claiming to listen would be wrong.
  println(
    "relay listening on \{addr}, token " +
      (if token is Some(_) {
        "required"
      } else {
        "not required (local development)"
      }),
  )
  @core.serve_with(server, @core.Relay::new(token, 1_048_576, 64))
}
