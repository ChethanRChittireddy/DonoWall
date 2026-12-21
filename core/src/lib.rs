uniffi::setup_scaffolding!();

#[derive(uniffi::Record, Clone, Debug, PartialEq)]
pub struct ChatBadge {
    pub key: String,
    pub version: String,
}

#[derive(uniffi::Record, Clone, Debug, PartialEq)]
pub struct ChatMessage {
    pub id: u64,
    pub author: String,
    pub login: String,
    pub color: u32,
    pub body: String,
    pub badges: Vec<ChatBadge>,
    pub emotes: std::collections::HashMap<String, String>,
    pub remote_id: String,
    pub parent_id: String,
    pub thread_id: String,
    pub sent_ms: u64,
    pub user_id: String,
    pub activity: String,
    pub source_room: String,
    pub parent_login: String,
}

const USERS: &[&str] = &[
    "miso",
    "LunarLoop",
    "pixelpanda",
    "cobalt",
    "kitsune",
    "raincheck",
    "MangoTea",
    "nova",
    "零時",
    "softserve",
    "orbitals",
    "jetlag",
];
const LINES: &[&str] = &[
    "no way that worked catJAM",
    "@miso did anyone clip that?",
    "I went to get water for two minutes and somehow we made it all the way back to the final boss",
    "WideEgg ONE MORE RUN",
    "こんにちは！ SourPls glad I caught the stream",
    "@MangoTea, that dodge was frame perfect",
    "wait for the second jump 👀",
    "gg catJAM catJAM catJAM",
    "Sadge what song is playing?",
    "If you take the shortcut through the courtyard you can save another ten seconds before the bridge.",
    "مرحبا بالجميع 🌙",
    "PACING FOR A PB",
    "first time here, loving the vibes catJAM",
    "we believe SourPls 🙌",
    "café break ☕️",
    "that was the cleanest run yet",
    "the soundtrack here is so good catJAM",
];

#[uniffi::export]
pub fn replay(start: u64, count: u32) -> Vec<ChatMessage> {
    (0..count.min(4096))
        .map(|offset| {
            let id = start.saturating_add(offset.into());
            let seed = (id as usize).wrapping_mul(2654435761);
            let user = (seed >> 17) % USERS.len();
            ChatMessage {
                id,
                badges: match user {
                    1 => vec!["moderator", "subscriber", "premium"],
                    4 | 8 => vec!["vip", "subscriber"],
                    2 | 5 | 10 => vec!["subscriber"],
                    7 => vec!["broadcaster"],
                    _ => vec![],
                }
                .into_iter()
                .map(|key| ChatBadge {
                    key: key.into(),
                    version: "1".into(),
                })
                .collect(),
                remote_id: format!("replay-{id}"),
                parent_id: if id > 2 && id % 11 == 0 {
                    format!("replay-{}", id - 2)
                } else {
                    String::new()
                },
                thread_id: String::new(),
                sent_ms: 0,
                user_id: String::new(),
                activity: String::new(),
                source_room: String::new(),
                parent_login: String::new(),
                emotes: Default::default(),
                author: USERS[user].into(),
                login: USERS[user].to_lowercase(),
                color: (user % 6) as u32,
                body: LINES[(seed >> 12) % LINES.len()].into(),
            }
        })
        .collect()
}

#[test]
fn batching_preserves_order() {
    assert_eq!([replay(0, 98), replay(98, 402)].concat(), replay(0, 500));
}

#[derive(uniffi::Enum, Debug)]
pub enum ChatEvent {
    Joined,
    Message {
        message: ChatMessage,
    },
    Delete {
        target: String,
    },
    ClearRoom,
    Moderate {
        user: String,
        login: String,
        seconds: Option<u32>,
    },
    Notice {
        text: String,
    },
    Unavailable,
}

#[uniffi::export]
pub fn parse_chat(line: String, channel: String) -> Option<ChatEvent> {
    let (tags, rest) = match line.strip_prefix('@') {
        Some(s) => s.split_once(' ')?,
        None => ("", line.as_str()),
    };
    let tag = |key: &str| {
        tags.split(';')
            .filter_map(|x| x.split_once('='))
            .find(|(name, _)| *name == key)
            .map_or("", |(_, v)| v)
    };
    let (sender, command) = rest.strip_prefix(':')?.split_once(' ')?;
    let (kind, args) = command.split_once(' ')?;
    let (room, body) = args.split_once(" :").unwrap_or((args, ""));
    if room.strip_prefix('#')? != channel {
        return None;
    }
    Some(match kind {
        "ROOMSTATE" | "JOIN" => ChatEvent::Joined,
        "PART" => ChatEvent::Unavailable,
        "NOTICE" => match tag("msg-id") {
            "msg_channel_suspended" | "msg_banned" | "msg_room_not_found" => ChatEvent::Unavailable,
            _ if !body.is_empty() => ChatEvent::Notice { text: body.into() },
            _ => return None,
        },
        "CLEARMSG" if !tag("target-msg-id").is_empty() => ChatEvent::Delete {
            target: tag("target-msg-id").into(),
        },
        "CLEARCHAT" => {
            let user = tag("target-user-id");
            if user.is_empty() && body.is_empty() {
                // Never turn a malformed targeted event into a whole-room clear.
                if args != room
                    || tags
                        .split(';')
                        .any(|t| t.starts_with("target-user-id=") || t.starts_with("ban-duration="))
                {
                    return None;
                }
                ChatEvent::ClearRoom
            } else {
                ChatEvent::Moderate {
                    user: user.into(),
                    login: body.into(),
                    seconds: match tag("ban-duration") {
                        "" => None,
                        duration => Some(duration.parse().ok()?),
                    },
                }
            }
        }
        "PRIVMSG" | "USERNOTICE" => {
            let login = if kind == "USERNOTICE" {
                tag("login")
            } else {
                sender.split('!').next()?
            };
            let number = |key| tag(key).parse::<u32>().ok().filter(|n| *n > 0);
            let notice = match tag("msg-id") {
                "sharedchatnotice" => tag("source-msg-id"),
                id => id,
            };
            let activity = if kind == "PRIVMSG" {
                number("bits")
                    .map(|n| format!("Cheered {n} bits"))
                    .unwrap_or_default()
            } else {
                match notice {
                    "sub" => "Subscribed".into(),
                    "resub" => number("msg-param-cumulative-months")
                        .map(|n| format!("Resubscribed · {n} months"))
                        .unwrap_or_else(|| "Resubscribed".into()),
                    "subgift" | "anonsubgift" => format!(
                        "Gifted a sub to {}",
                        tag("msg-param-recipient-display-name")
                    ),
                    "submysterygift" | "anonsubmysterygift" => format!(
                        "Gifted {} subs",
                        number("msg-param-mass-gift-count").unwrap_or(1)
                    ),
                    "raid" => format!(
                        "Raided with {} viewers",
                        number("msg-param-viewerCount").unwrap_or(0)
                    ),
                    "announcement" => "Announcement".into(),
                    _ => return None,
                }
            };
            let source = tag("source-room-id");
            let author = match tag("display-name") {
                "" => login,
                other => other,
            };
            let mut emotes = std::collections::HashMap::new();
            // Twitch IRC ranges index Unicode scalar values, including both endpoints.
            for item in tag("emotes").split('/') {
                let Some((id, ranges)) = item.split_once(':') else {
                    continue;
                };
                if id.is_empty() || !id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_') {
                    continue;
                }
                let Some((a, b)) = ranges.split(',').next()?.split_once('-') else {
                    continue;
                };
                if let (Ok(start), Ok(end)) = (a.parse::<usize>(), b.parse::<usize>()) {
                    if start <= end && end < body.len() && end - start < 100 {
                        let name: String = body.chars().skip(start).take(end - start + 1).collect();
                        if !name.is_empty() {
                            emotes.insert(name, id.to_owned());
                        }
                    }
                }
            }
            ChatEvent::Message {
                message: ChatMessage {
                    id: 0,
                    remote_id: tag("id").into(),
                    parent_id: tag("reply-parent-msg-id").into(),
                    thread_id: tag("reply-thread-parent-msg-id").into(),
                    sent_ms: tag("tmi-sent-ts").parse().unwrap_or(0),
                    user_id: tag("user-id").into(),
                    activity,
                    source_room: if source != tag("room-id")
                        && source.len() <= 24
                        && source.bytes().all(|b| b.is_ascii_digit())
                    {
                        source.into()
                    } else {
                        String::new()
                    },
                    parent_login: tag("reply-parent-user-login").to_ascii_lowercase(),
                    author: if author.is_empty() {
                        "Twitch".into()
                    } else {
                        author.into()
                    },
                    login: login.to_ascii_lowercase(),
                    body: body.into(),
                    emotes,
                    color: login
                        .bytes()
                        .fold(0u32, |a, b| a.wrapping_mul(31).wrapping_add(b.into()))
                        % 6,
                    badges: tag("badges")
                        .split(',')
                        .filter_map(|b| b.split_once('/'))
                        .map(|(key, version)| ChatBadge {
                            key: key.into(),
                            version: version.into(),
                        })
                        .collect(),
                },
            }
        }
        _ => return None,
    })
}

#[test]
fn parses_unicode_emotes_and_roles() {
    let line = "@id=m;user-id=3;badges=moderator/1,subscriber/6;display-name=零時;emotes=25:2-6 :user!a PRIVMSG #test :🌙 Kappa";
    let Some(ChatEvent::Message { message }) = parse_chat(line.into(), "test".into()) else {
        panic!()
    };
    assert_eq!(message.emotes["Kappa"], "25");
    assert_eq!(message.badges[0].key, "moderator");
    assert_eq!(message.badges[1].key, "subscriber");
    assert_eq!(message.badges[1].version, "6");
    assert_eq!(message.author, "零時");
    assert_eq!(message.login, "user");
    assert!(parse_chat(line.into(), "wrong".into()).is_none());
}

#[test]
fn clears_are_scoped() {
    assert!(
        matches!(parse_chat("@target-user-id=43 :tmi CLEARCHAT #a :foo".into(),"a".into()), Some(ChatEvent::Moderate{user,seconds:None,..}) if user=="43")
    );
    assert!(
        matches!(parse_chat("@target-msg-id=ab :tmi CLEARMSG #a :foo".into(),"a".into()), Some(ChatEvent::Delete{target}) if target=="ab")
    );
}

#[test]
fn distinguishes_moderation_targets() {
    let parse = |line: &str| parse_chat(line.into(), "a".into());
    assert!(
        matches!(parse("@ban-duration=60 :tmi CLEARCHAT #a :foo"), Some(ChatEvent::Moderate{login,seconds:Some(60),..}) if login=="foo")
    );
    assert!(matches!(
        parse(":tmi CLEARCHAT #a"),
        Some(ChatEvent::ClearRoom)
    ));
    assert!(parse(":tmi CLEARMSG #a :foo").is_none());
    assert!(parse("@ban-duration=10 :tmi CLEARCHAT #a").is_none());
    assert!(parse(":tmi CLEARCHAT #b").is_none());
}

#[test]
fn reply_references_only_the_parent_id() {
    let line = "@id=b;reply-parent-msg-id=a;reply-thread-parent-msg-id=root;reply-parent-msg-body=removed;tmi-sent-ts=123 :demo!x PRIVMSG #test :hey";
    let Some(ChatEvent::Message { message }) = parse_chat(line.into(), "test".into()) else {
        panic!()
    };
    assert_eq!(message.parent_id, "a");
    assert_eq!(message.thread_id, "root");
    assert_eq!(message.sent_ms, 123);
    assert_eq!(message.body, "hey");
}

#[test]
fn viewer_events() {
    let parse = |s: &str| parse_chat(s.into(), "x".into());
    assert!(matches!(
        parse("@msg-id=slow_on :tmi.twitch.tv NOTICE #x :Slow mode"),
        Some(ChatEvent::Notice { .. })
    ));
    assert!(matches!(
        parse("@msg-id=msg_channel_suspended :tmi.twitch.tv NOTICE #x :Suspended"),
        Some(ChatEvent::Unavailable)
    ));
    for (id, expected) in [
        ("raid", "Raided with 42 viewers"),
        ("sub", "Subscribed"),
        ("announcement", "Announcement"),
        ("submysterygift", "Gifted 5 subs"),
    ] {
        let line = format!("@login=miso;msg-id={id};msg-param-viewerCount=42;msg-param-mass-gift-count=5 :tmi.twitch.tv USERNOTICE #x");
        let Some(ChatEvent::Message { message }) = parse(&line) else {
            panic!()
        };
        assert_eq!(message.activity, expected);
        assert_eq!(message.login, "miso");
    }
    let Some(ChatEvent::Message{message}) = parse("@source-room-id=2;room-id=1;bits=50;reply-parent-user-login=Alice :bob!b PRIVMSG #x :Cheer50") else { panic!() };
    assert_eq!(message.activity, "Cheered 50 bits");
    assert_eq!(message.source_room, "2");
    assert_eq!(message.parent_login, "alice");
}
