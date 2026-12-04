import Foundation

/// How Claude Code's hook events set what its Oyl shows: done only once its agents in the
/// background are too; one of its agents finishing says nothing of it; what's waiting on you;
/// whether a turn's over, by its transcript. (Made-up events; nothing's read or sent.)
@MainActor
enum AgentStateTest {
    static func run() {
        let check = Harness.check
        let running: [String: Any] = ["background_tasks": [["type": "subagent", "status": "running", "agent_type": "general-purpose"]]]
        let stop = AgentInbox.activity(after: "Stop", running)
        check(stop?.0 == .thinking && stop?.1 == "an agent at work in the background", "its turn over with an agent still at work: not done (\(String(describing: stop)))")
        let two: [String: Any] = ["background_tasks": [["type": "subagent", "status": "running"], ["type": "workflow", "status": "pending"],
                                                      ["type": "bash", "status": "running"]]]
        check(AgentInbox.activity(after: "Stop", two)?.1 == "2 agents at work in the background", "two agents (a command left running doesn't count)")
        check(AgentInbox.activity(after: "Stop", ["background_tasks": [["type": "bash", "status": "running"]]])?.0 == .done,
              "only a command left running in the background (a server, say): done")
        check(AgentInbox.activity(after: "Stop", ["background_tasks": [["type": "subagent", "status": "completed"]]])?.0 == .done,
              "its agents all finished: done")
        check(AgentInbox.activity(after: "Stop", [:])?.0 == .done, "nothing in the background: done")
        check(AgentInbox.activity(after: "SubagentStop", running) == nil, "one of its agents finishing says nothing of the session")
        check(AgentInbox.backgroundAgents(running) == 1 && AgentInbox.backgroundAgents([:]) == nil, "the background counted, when it's said")
        check(AgentInbox.activity(after: "Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission to use Bash"])?.0 == .waiting,
              "a permission prompt: waiting on you")
        check(AgentInbox.activity(after: "Notification", ["notification_type": "idle_prompt", "message": "Claude is waiting for your input"]) == nil,
              "idle: says nothing new")
        check(AgentInbox.activity(after: "Notification", ["notification_type": "agent_needs_input", "message": "a question"])?.0 == .waiting,
              "an agent's question: waiting on you")
        check(WebAgents.saysYes("Allow once") && WebAgents.saysYes("Approve plan") && WebAgents.saysYes("Confirm"),
              "a page's yes: allow, approve or confirm first")
        check(!WebAgents.saysYes("Allowed") && !WebAgents.saysYes("Always allow") && !WebAgents.saysYes("Confirmed")
              && !WebAgents.saysYes("Cookie settings: allow all") && !WebAgents.saysYes("")
              && !WebAgents.saysYes("Allow all") && !WebAgents.saysYes("Confirm my choices"),
              "not a yes: a past tense, an always, a word further in, a cookie banner")

        func line(_ entry: [String: Any]) -> String { String(data: try! JSONSerialization.data(withJSONObject: entry), encoding: .utf8)! }
        let over = [line(["type": "user", "message": ["role": "user", "content": "do it"]]),
                    line(["type": "assistant", "message": ["role": "assistant", "stop_reason": "end_turn", "content": [["type": "text", "text": "done"]]]])]
        check(AgentLife.turnIsOver(tail: over.joined(separator: "\n")) == true, "its last message Claude's, ending its turn: over")
        let atTool = over + [line(["type": "assistant", "message": ["role": "assistant", "stop_reason": "tool_use",
                                                                     "content": [["type": "tool_use", "name": "Bash", "input": [:]]]]])]
        check(AgentLife.turnIsOver(tail: atTool.joined(separator: "\n")) == false, "at a tool: not over")
        let sidechain = over + [line(["type": "assistant", "isSidechain": true, "message": ["role": "assistant", "content": [["type": "tool_use", "name": "Bash"]]]])]
        check(AgentLife.turnIsOver(tail: sidechain.joined(separator: "\n")) == true, "a subagent's message after it doesn't count")
    }
}
