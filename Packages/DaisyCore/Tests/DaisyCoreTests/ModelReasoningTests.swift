// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  ModelReasoningTests.swift
//  DaisyCoreTests
//
//  A reasoning model's thinking, taken off the front of its answer
//  (02.11.2026 on the Mac; here with the code since 01.12). What the
//  Mac's passes do with the answer after that is tested there
//  (DaisyTests/ModelReasoningTests.swift).
//

import Foundation
import Testing
@testable import DaisyCore

struct ModelReasoningTests {
    private let envelope = #"{"summary":"","sections":[],"actionItems":[],"clientFollowUp":"Перенесём созвон на четверг."}"#

    @Test("Thinking in front of the answer is taken off, a JSON draft inside it included")
    func leadingThinkWithDraft() {
        let reply = """
        <think>
        The user wants it polished. Draft: {"summary":"","sections":[],"actionItems":[],"clientFollowUp":"DRAFT from the thinking"}
        Hmm, shorter is better.
        </think>

        \(envelope)
        """
        #expect(ModelReasoning.answer(from: reply) == envelope)
    }

    @Test("Every tag the reasoning models use, in any case, one block after another")
    func everyTag() {
        for (open, close) in [("<THINK>", "</THINK>"), ("<thinking>", "</thinking>"), ("<reasoning>", "</reasoning>"),
                              ("<thought>", "</thought>"), ("<seed:think>", "</seed:think>"), ("[THINK]", "[/THINK]"),
                              ("◁think▷", "◁/think▷")] {
            let reply = "\(open)plan {\"clientFollowUp\":\"draft\"}\(close)\n<think>again</think>\(envelope)"
            #expect(ModelReasoning.answer(from: reply) == envelope, "\(open)")
        }
    }

    @Test("A reply that starts mid-thought (the template sent the opener) loses everything up to the closer")
    func templateOpener() {
        let reply = "Okay, so I should write {\"clientFollowUp\":\"draft\"} first.\n</think>\n\n\(envelope)"
        #expect(ModelReasoning.answer(from: reply) == envelope)
    }

    @Test("Thinking cut off before it closed is no answer at all")
    func unclosedThinking() {
        #expect(ModelReasoning.answer(from: "<think>Let me draft {\"clientFollowUp\":\"draft\"} and") == "")
    }

    @Test("gpt-oss: the final channel is the answer, analysis alone is none")
    func harmony() {
        let reply = "<|channel|>analysis<|message|>Draft {\"clientFollowUp\":\"draft\"}<|end|><|start|>assistant<|channel|>final<|message|>\(envelope)<|return|>"
        #expect(ModelReasoning.answer(from: reply) == envelope)
        #expect(ModelReasoning.answer(from: "<|channel|>analysis<|message|>Still thinking {\"a\":1}") == "")
    }

    @Test("Thinking inside the answer's own text comes off its front, unless the person's text starts that way")
    func thinkingInsideTheValue() {
        let dictation = "перенесём на четверг, если всем удобно"
        #expect(ModelReasoning.withoutLeadingThinking("<think>They want it short.</think>\nПеренесём на четверг.", unlessIn: dictation)
                == "Перенесём на четверг.")
        #expect(ModelReasoning.withoutLeadingThinking("<think>They want it short, so", unlessIn: dictation) == "")
        // A selected prompt template that opens with its own tag stays whole.
        let template = "<thinking>\nConsider the user\n</thinking>\nAnswer briefly."
        #expect(ModelReasoning.withoutLeadingThinking("<thinking>\nConsider the user\n</thinking>\nAnswer briefly, please.",
                                                       unlessIn: "исправь опечатки\n\(template)")
                == "<thinking>\nConsider the user\n</thinking>\nAnswer briefly, please.")
    }

    @Test("A tag that is part of the answer stays, and a reply without thinking is untouched")
    func plainReply() {
        #expect(ModelReasoning.withoutLeadingThinking("Use <think> tags carefully.") == "Use <think> tags carefully.")
        #expect(ModelReasoning.answer(from: "  \(envelope)\n") == envelope)
        // A closer the answer doesn't follow directly is the answer's own text.
        let code = #"{"clientFollowUp":"drop </think> from the reply"}"#
        #expect(ModelReasoning.answer(from: code) == code)
    }
}
