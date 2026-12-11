import Foundation

// Self-test suite of the voice seam's policy (SPEC §10.16). Owned by WP-4. Nothing of voice ships in P0 / P1; this
// only pins the rules the future layer must obey.

final class ClientVoiceSuite: ClientSuite {
    override class var name: String { "client.voice" }
    override class var order: Int { 290 }
    override class var summary: String { "voice policy: dangerous approvals / external sends never by voice; mic pauses on lock and low battery" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("client.voice")
        guard let busy = SelfTest.load(Snapshot.self, env.fixturesDir, "snapshot-busy"),
              let danger = busy.request("req_force_push"), let send = busy.request("req_send_slack"),
              let plain = busy.request("req_cmd_tests"), let question = busy.request("req_q_judge"),
              let plan = busy.request("req_plan_openrouter"), let form = busy.request("req_form_notion") else {
            t.check(false, "snapshot-busy requests load")
            return
        }
        t.check(!VoicePolicy.mayApproveByVoice(danger), "a force push is never approved by voice")
        t.check(!VoicePolicy.mayApproveByVoice(send), "an external send is never approved by voice")
        t.check(VoicePolicy.mayApproveByVoice(plain), "a plain command may be")
        t.check(VoicePolicy.mayApproveByVoice(question) && VoicePolicy.mayApproveByVoice(plan), "questions and plans may be answered")
        t.check(!VoicePolicy.mayApproveByVoice(form), "forms need bb")
        let allowDanger = VoicePolicy.gate(.decide(requestId: danger.id, decision: .allowOnce), request: danger)
        t.check(!allowDanger.allowed, "voice gate refuses a dangerous Allow")
        let allowPlain = VoicePolicy.gate(.decide(requestId: plain.id, decision: .allowOnce), request: plain)
        t.check(allowPlain.allowed && allowPlain.needsConfirmation, "approvals by voice need the confirmation phrase + card")
        t.check(VoicePolicy.gate(.decide(requestId: danger.id, decision: .deny), request: danger).allowed, "deny by voice is fine")
        t.check(!VoicePolicy.gate(.decide(requestId: "x", decision: .allowOnce), request: nil).allowed, "unknown request → no")
        let answer = VoicePolicy.gate(.answer(requestId: question.id, answers: [:]), request: question)
        t.check(answer.allowed && !answer.needsConfirmation, "«вариант два» answers directly")
        t.check(!VoicePolicy.gate(.setSetting(key: "hotkey", value: "ctrl+k"), request: nil).allowed, "settings are not voice intents")
        t.check(VoicePolicy.gate(.quiet(until: .oneHour), request: nil).allowed, "«тишина на час»")
        t.check(!VoicePolicy.microphoneAllowed(locked: true, alwaysOnOptIn: true, pushToTalkHeld: true, onBattery: false,
                                               batteryPercent: nil), "the mic pauses on lock")
        t.check(!VoicePolicy.microphoneAllowed(locked: false, alwaysOnOptIn: true, pushToTalkHeld: false, onBattery: true,
                                               batteryPercent: 15), "…and on battery below 20 %")
        t.check(VoicePolicy.microphoneAllowed(locked: false, alwaysOnOptIn: false, pushToTalkHeld: true, onBattery: true,
                                              batteryPercent: 60), "push-to-talk works")
        t.check(!VoicePolicy.microphoneAllowed(locked: false, alwaysOnOptIn: false, pushToTalkHeld: false, onBattery: false,
                                               batteryPercent: nil), "no always-on mic without opt-in")
        t.equal(VoicePolicy.wakePhrases.first, "Домовой", "wake phrase «Домовой»")
    }
}
