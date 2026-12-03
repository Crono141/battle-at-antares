#include "pch.h"

#include "antares/chat_conversations.h"
#include "doctest/doctest.h"

#include <cstring>

using namespace antares::chat;

DOCTEST_TEST_CASE("conversation ids: pairs agree on both machines, started ones never collide with them") {
    DOCTEST_CHECK(Pair_Id(1, 4) == Pair_Id(4, 1));
    DOCTEST_CHECK(Is_Pair(Pair_Id(0, 7)));
    DOCTEST_CHECK((Pair_Id(2, 5) & 0xFF) == (Bit(2) | Bit(5)));
    DOCTEST_CHECK(!Is_Pair(New_Id(0, 0)));
    DOCTEST_CHECK(New_Id(0, 0) != k_global);
    DOCTEST_CHECK(New_Id(3, 9) != New_Id(4, 9));
    DOCTEST_CHECK(Bit(-1) == 0);
    DOCTEST_CHECK(Bit(8) == 0);
}

DOCTEST_TEST_CASE("the conversation packet: encoded, decoded, and refused when malformed") {
    const s_packet p = Encode(New_Id(1, 2), Bit(1) | Bit(3), k_line, "hello");
    s_packet q = {};
    DOCTEST_REQUIRE(Decode(&p, sizeof(p), &q));
    DOCTEST_CHECK(q.conv == p.conv);
    DOCTEST_CHECK(q.members == p.members);
    DOCTEST_CHECK(std::string(q.text) == "hello");
    // Long text is cut to the original's 80 characters.
    const s_packet long_one = Encode(New_Id(1, 3), Bit(1), k_line, std::string(200, 'x'));
    DOCTEST_CHECK(strlen(long_one.text) == k_text_max);
    // The wrong size, the global channel, no members, an unknown kind: refused.
    DOCTEST_CHECK(!Decode(&p, sizeof(p) - 1, &q));
    s_packet bad = p;
    bad.conv = k_global;
    DOCTEST_CHECK(!Decode(&bad, sizeof(bad), &q));
    bad = p;
    bad.members = 0;
    DOCTEST_CHECK(!Decode(&bad, sizeof(bad), &q));
    bad = p;
    bad.kind = 7;
    DOCTEST_CHECK(!Decode(&bad, sizeof(bad), &q));
    // No NUL from the wire: the text is still cut.
    bad = p;
    memset(bad.text, 'y', sizeof(bad.text));
    DOCTEST_REQUIRE(Decode(&bad, sizeof(bad), &q));
    DOCTEST_CHECK(strlen(q.text) == sizeof(q.text) - 1);
}

DOCTEST_TEST_CASE("a conversation line goes only to its playing members, never to a third player") {
    const uint8_t members = Bit(0) | Bit(2);
    const uint8_t humans = Bit(0) | Bit(1) | Bit(2);
    DOCTEST_CHECK(Recipients(members, humans, 0) == Bit(2)); // not the sender, not player 1
    DOCTEST_CHECK(Recipients(members, Bit(0), 0) == 0); // player 2 gone (eliminated or computer)
    DOCTEST_CHECK(Recipients(Bit(0) | Bit(1) | Bit(2), humans, 1) == (Bit(0) | Bit(2)));
}

DOCTEST_TEST_CASE("a receiver accepts only lines meant for it from members") {
    const uint32_t conv = New_Id(0, 1);
    Store store;
    // Player 1 isn't a member: player 2's machine refuses its line.
    DOCTEST_CHECK(store.Receive(1, 2, Encode(conv, Bit(0) | Bit(2), k_line, "x")) == k_rejected);
    // A line for others reaching player 1: refused (privacy if a packet strays).
    DOCTEST_CHECK(store.Receive(0, 1, Encode(conv, Bit(0) | Bit(2), k_line, "x")) == k_rejected);
    // The first line of a new conversation creates it.
    DOCTEST_CHECK(store.Receive(0, 2, Encode(conv, Bit(0) | Bit(2), k_line, "hi")) == k_said);
    DOCTEST_REQUIRE(store.Find(conv) != nullptr);
    DOCTEST_CHECK(store.Find(conv)->members == (Bit(0) | Bit(2)));
    // A later packet can't smuggle a non-member in by naming them.
    DOCTEST_CHECK(store.Receive(1, 2, Encode(conv, Bit(0) | Bit(1) | Bit(2), k_line, "sneak")) == k_rejected);
    // A member's invitation grows the list; the invited player's lines then count.
    DOCTEST_CHECK(store.Receive(0, 2, Encode(conv, Bit(0) | Bit(1) | Bit(2), k_members, "")) == k_updated);
    DOCTEST_CHECK(store.Receive(1, 2, Encode(conv, Bit(0) | Bit(1) | Bit(2), k_line, "hello")) == k_said);
    // Lists only grow: an old list doesn't drop anyone.
    DOCTEST_CHECK(store.Receive(0, 2, Encode(conv, Bit(0) | Bit(2), k_line, "again")) == k_said);
    DOCTEST_CHECK(store.Find(conv)->members == (Bit(0) | Bit(1) | Bit(2)));
    // Nobody receives from themselves.
    DOCTEST_CHECK(store.Receive(2, 2, Encode(conv, Bit(0) | Bit(2), k_line, "me")) == k_rejected);
}

DOCTEST_TEST_CASE("a meeting's conversation is exactly its two leaders") {
    Store store;
    const uint32_t pair = Pair_Id(0, 3);
    DOCTEST_CHECK(store.Receive(0, 3, Encode(pair, Bit(0) | Bit(3), k_line, "greetings")) == k_said);
    // Its members can't be stretched by a packet, nor by an invitation.
    DOCTEST_CHECK(store.Receive(0, 3, Encode(pair, Bit(0) | Bit(3) | Bit(5), k_line, "x")) == k_rejected);
    DOCTEST_CHECK(!store.Invite(pair, 5));
    // The same pair from the other side is the same conversation.
    store.Ensure(Pair_Id(3, 0), Bit(0) | Bit(3));
    DOCTEST_CHECK(store.All().size() == 1);
    // A started conversation takes invitations.
    const uint32_t group = New_Id(3, 1);
    store.Ensure(group, Bit(3) | Bit(0));
    DOCTEST_CHECK(store.Invite(group, 5));
    DOCTEST_CHECK(store.Find(group)->members == (Bit(0) | Bit(3) | Bit(5)));
}

DOCTEST_TEST_CASE("cross-play: the hello packet, and lines for members who read only the original chat") {
    const s_hello hello = Hello();
    DOCTEST_CHECK(Hello_Caps(&hello, sizeof(hello)) == k_cap_conversations);
    DOCTEST_CHECK(Hello_Caps(&hello, sizeof(hello) - 1) == 0);
    s_hello other = hello;
    other.magic = 0;
    DOCTEST_CHECK(Hello_Caps(&other, sizeof(other)) == 0);
    DOCTEST_CHECK(Fallback_Text({"Crono", "Seurak"}, "hi") == "(private: Crono, Seurak) hi");
    DOCTEST_CHECK(Fallback_Text({}, "hi") == "(private) hi");
    DOCTEST_CHECK(Fallback_Text({"A"}, std::string(200, 'x')).size() == k_text_max);
    DOCTEST_CHECK(k_hello_packet != k_conversation_packet);
}
