CREATE TABLE vpn_intent (
    singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
    vpn_requested INTEGER NOT NULL CHECK (vpn_requested IN (0, 1)),
    profile_id TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE
);
