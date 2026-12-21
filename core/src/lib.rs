uniffi::setup_scaffolding!();

#[derive(uniffi::Record, Clone, Debug, PartialEq)]
pub struct ChatMessage {
    pub id: u64,
    pub author: String,
    pub color: u32,
    pub body: String,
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
    "no way that worked :heart:",
    "chat did anyone clip that?",
    "I went to get water for two minutes and somehow we made it all the way back to the final boss",
    "ONE MORE RUN",
    "こんにちは！ :heart: glad I caught the stream",
    "that dodge was frame perfect",
    "wait for the second jump 👀",
    "gg :heart: :heart: :heart:",
    "what song is playing?",
    "If you take the shortcut through the courtyard you can save another ten seconds before the bridge.",
    "مرحبا بالجميع 🌙",
    "PACING FOR A PB",
    "first time here, loving the vibes :heart:",
    "we believe 🙌",
    "café break ☕️",
    "that was the cleanest run yet",
    "the soundtrack here is so good :heart:",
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
                author: USERS[user].into(),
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
