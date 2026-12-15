use serde_json::{json, Value};
use std::error::Error;
use std::net::TcpStream;
use std::time::Duration;
use tungstenite::{Message, WebSocket};

type Result<T> = std::result::Result<T, Box<dyn Error>>;

fn connect(endpoint: &str) -> Result<TcpStream> {
    let socket = TcpStream::connect_timeout(&endpoint.parse()?, Duration::from_secs(10))?;
    socket.set_read_timeout(Some(Duration::from_secs(50)))?;
    socket.set_write_timeout(Some(Duration::from_secs(10)))?;
    Ok(socket)
}

fn call(
    ws: &mut WebSocket<TcpStream>,
    id: u64,
    method: &str,
    params: Value,
    session: Option<&str>,
) -> Result<Value> {
    let mut request = json!({"id": id, "method": method, "params": params});
    if let Some(s) = session {
        request["sessionId"] = json!(s);
    }
    ws.send(Message::text(request.to_string()))?;
    loop {
        let Message::Text(text) = ws.read()? else {
            continue;
        };
        let reply: Value = serde_json::from_str(&text)?;
        if reply["id"].as_u64() != Some(id) {
            continue;
        }
        if !reply["error"].is_null() {
            return Err(format!("{method}: {}", reply["error"]).into());
        }
        return Ok(reply["result"].clone());
    }
}

fn main() -> Result<()> {
    let uri = std::env::args()
        .nth(1)
        .ok_or("expected a browser endpoint")?;
    let preview = std::env::var("BROWSER_PREVIEW_URL")?;
    let address = uri
        .strip_prefix("ws://")
        .and_then(|s| s.split_once('/'))
        .ok_or_else(|| format!("browser allocation failed: {uri}"))?
        .0;
    // The guest announces its loopback listener before vmnet's forwarding
    // path necessarily accepts the first connection from the participant.
    let deadline = std::time::Instant::now() + Duration::from_secs(5);
    let (mut ws, _) = loop {
        let handshake =
            connect(address).and_then(|socket| Ok(tungstenite::client(uri.as_str(), socket)?));
        match handshake {
            Ok(browser) => break browser,
            Err(_) if std::time::Instant::now() < deadline => {
                std::thread::sleep(Duration::from_millis(100));
            }
            Err(error) => return Err(error),
        }
    };
    let tab = call(
        &mut ws,
        1,
        "Target.createTarget",
        json!({"url": preview}),
        None,
    )?;
    let target = tab["targetId"].as_str().ok_or("missing CDP target")?;
    let attached = call(
        &mut ws,
        2,
        "Target.attachToTarget",
        json!({"targetId":target,"flatten":true}),
        None,
    )?;
    let session = attached["sessionId"]
        .as_str()
        .ok_or("missing CDP session")?;
    for (expression, expected) in [
        ("document.title", "Counter"),
        ("document.querySelector('a').click(); 'clicked'", "clicked"),
        ("document.querySelector('h1').textContent", "Count: 1"),
    ] {
        let deadline = std::time::Instant::now() + Duration::from_secs(20);
        loop {
            let reply = call(
                &mut ws,
                3,
                "Runtime.evaluate",
                json!({"expression": expression, "returnByValue": true}),
                Some(session),
            )?;
            if reply["result"]["value"].as_str() == Some(expected) {
                println!("{expected}");
                break;
            }
            if std::time::Instant::now() >= deadline {
                return Err(format!("{expression}: expected {expected}, got {reply}").into());
            }
            std::thread::sleep(Duration::from_millis(100));
        }
    }
    Ok(())
}
