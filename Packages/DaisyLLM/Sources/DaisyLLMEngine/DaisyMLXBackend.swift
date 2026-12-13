// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  DaisyMLXBackend.swift
//  DaisyLLMEngine
//
//  The model, through MLX: loads an mlx-community folder (Qwen 3.5 4B
//  4-bit, the spike's layout), keeps it loaded until the helper exits on
//  idle, and runs one request — thinking off, the prompt read in chunks
//  with progress, the answer constrained to the request's JSON Schema.
//  The way the spike ran it (`main.swift`, 28.10), plus the grammar.
//
//  Its own log lines carry counts and timings only, never prompt or
//  answer text. (MLX's guided loop logs a prefix of the answer at info
//  level, which the unified log redacts as private.)
//

import Foundation
import DaisyLLMKit
import MLX
import MLXEmbedders
import MLXGuidedGeneration
import MLXLLM
import MLXLMCommon
import os

public actor DaisyMLXBackend: DaisyLLMBackend {
    private struct Loaded {
        let path: String
        let container: ModelContainer
        var grammarTokenizer: GrammarTokenizer?
        /// Bloom's LoRA, while requests name it (`adapterDirectory`).
        var adapterPath: String?
        var adapter: (any ModelAdapter)?
    }

    private struct Outcome: Sendable {
        var text: String
        var promptTokens: Int
        var outputTokens: Int
        var promptSeconds: Double
        var generateSeconds: Double
    }

    /// The spike read prompts 2 048 tokens a forward (as mlx_lm does).
    static let defaultPrefillStepSize = 2048
    private static let log = Logger(subsystem: DaisyLLMWire.serviceName, category: "engine")

    private var loaded: Loaded?
    /// Bloom's classifier (`classifierPairs`): ~90 MB, kept beside the
    /// generation model rather than in its place.
    private var classifier: (path: String, container: EmbedderModelContainer)?
    /// MLX's own allocator ceiling, put back for a request without one.
    private var defaultMemoryLimit: Int?

    public init() {}

    public func run(
        _ request: DaisyLLMRequest,
        progress: @escaping @Sendable (DaisyLLMProgress.Stage) -> Void
    ) async throws -> DaisyLLMResponse {
        #if !arch(arm64)
        throw DaisyLLMFailure.unsupportedHardware
        #else
        let started = ContinuousClock.now
        if let pairs = request.classifierPairs {
            return try await classify(request, pairs: pairs, started: started)
        }
        let defaultLimit = defaultMemoryLimit ?? Memory.memoryLimit
        defaultMemoryLimit = defaultLimit
        Memory.memoryLimit = request.limits.memoryLimitBytes ?? defaultLimit
        let wasLoaded = loaded?.path == request.modelDirectory
        let container = try await container(for: request.modelDirectory, progress: progress)
        try await setAdapter(request.adapterDirectory, on: container)
        let loadSeconds = wasLoaded ? 0 : Self.seconds(since: started)
        var grammarTokenizer: GrammarTokenizer?
        if request.jsonSchema != nil {
            grammarTokenizer = try await self.grammarTokenizer(for: container)
        }
        try Task.checkCancellation()

        let outcome = try await container.perform { [grammarTokenizer] context in
            try await Self.respond(to: request, context: context, grammarTokenizer: grammarTokenizer, progress: progress)
        }
        let response = DaisyLLMResponse(
            id: request.id, text: outcome.text,
            promptTokens: outcome.promptTokens, outputTokens: outcome.outputTokens,
            loadSeconds: loadSeconds, promptSeconds: outcome.promptSeconds,
            generateSeconds: outcome.generateSeconds,
            peakMemoryBytes: Memory.peakMemory, language: request.language)
        Self.log.info("""
            \(request.id.uuidString, privacy: .public) lang=\(request.language ?? "-", privacy: .public) \
            prompt=\(response.promptTokens) out=\(response.outputTokens) load=\(response.loadSeconds)s \
            read=\(response.promptSeconds)s write=\(response.generateSeconds)s peak=\(response.peakMemoryBytes)
            """)
        return response
        #endif
    }

    // MARK: - Bloom's classifier

    /// Each pair scored as scripts/bloom/cls_infer.py does: XLM-R's pair
    /// layout (`<s> a </s></s> b </s>`, at most 128 tokens), one padded
    /// batch, the softmax's «yes».
    private func classify(
        _ request: DaisyLLMRequest, pairs: [[String]], started: ContinuousClock.Instant
    ) async throws -> DaisyLLMResponse {
        let wasLoaded = classifier?.path == request.modelDirectory
        let container = try await classifierContainer(for: request.modelDirectory)
        let loadSeconds = wasLoaded ? 0 : Self.seconds(since: started)
        let readStarted = ContinuousClock.now
        let (scores, tokens) = try await container.perform(nonSendable: pairs) { context, pairs in
            guard let model = context.model as? BertSequenceClassificationRerankerModel else {
                throw DaisyLLMFailure.modelUnreadable(detail: "not a BERT sequence classifier")
            }
            return try Self.score(pairs, model: model, tokenizer: context.tokenizer)
        }
        let response = DaisyLLMResponse(
            id: request.id, text: "", promptTokens: tokens, outputTokens: 0,
            loadSeconds: loadSeconds, promptSeconds: Self.seconds(since: readStarted), generateSeconds: 0,
            peakMemoryBytes: Memory.peakMemory, language: request.language, scores: scores)
        Self.log.info("""
            \(request.id.uuidString, privacy: .public) classify pairs=\(pairs.count) tokens=\(tokens) \
            load=\(response.loadSeconds)s run=\(response.promptSeconds)s
            """)
        return response
    }

    private func classifierContainer(for path: String) async throws -> EmbedderModelContainer {
        if let classifier, classifier.path == path { return classifier.container }
        classifier = nil
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("config.json").path) else {
            throw DaisyLLMFailure.modelNotFound(path: path)
        }
        do {
            let context = try await EmbedderModelFactory.shared._load(
                configuration: ResolvedModelConfiguration(directory: directory),
                tokenizerLoader: TransformersTokenizerLoader())
            let container = EmbedderModelContainer(context: context)
            classifier = (path, container)
            return container
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DaisyLLMFailure.modelUnreadable(detail: String(describing: error))
        }
    }

    static let classifierMaxTokens = 128

    /// The token ids of one pair, the first part cut when the two are
    /// longer than `classifierMaxTokens` (the term is a few tokens).
    static func pairTokens(_ a: [Int], _ b: [Int], bos: Int, eos: Int, max: Int = classifierMaxTokens) -> [Int] {
        let second = Array(b.prefix(Swift.max(0, max - 5)))
        let room = Swift.max(0, max - 4 - second.count)
        return [bos] + a.prefix(room) + [eos, eos] + second + [eos]
    }

    private static func score(
        _ pairs: [[String]], model: BertSequenceClassificationRerankerModel, tokenizer: any MLXLMCommon.Tokenizer
    ) throws -> ([Double], Int) {
        guard !pairs.isEmpty else { return ([], 0) }
        guard let bos = tokenizer.convertTokenToId("<s>"), let eos = tokenizer.convertTokenToId("</s>") else {
            throw DaisyLLMFailure.modelUnreadable(detail: "tokenizer has no <s> or </s>")
        }
        let pad = tokenizer.convertTokenToId("<pad>") ?? 1
        let rows = pairs.map { pair -> [Int] in
            let a = pair.first ?? "", b = pair.count > 1 ? pair[1] : ""
            return pairTokens(tokenizer.encode(text: a, addSpecialTokens: false),
                              tokenizer.encode(text: b, addSpecialTokens: false), bos: bos, eos: eos)
        }
        let width = rows.map(\.count).max() ?? 0
        var ids = [Int32](), mask = [Int32]()
        for row in rows {
            ids += row.map(Int32.init) + [Int32](repeating: Int32(pad), count: width - row.count)
            mask += [Int32](repeating: 1, count: row.count) + [Int32](repeating: 0, count: width - row.count)
        }
        let shape = [rows.count, width]
        let logits = model.score(
            MLXArray(ids, shape), positionIds: nil,
            tokenTypeIds: MLXArray.zeros(shape, type: Int32.self),
            attentionMask: MLXArray(mask, shape))
        let yes = softmax(logits.asType(.float32), axis: -1)[0..., 1]
        yes.eval()
        return (yes.asArray(Float.self).map(Double.init), rows.reduce(0) { $0 + $1.count })
    }

    /// The loaded model when it is this folder's; otherwise the old one
    /// goes first (two models at once would not fit) and this one loads.
    private func container(
        for path: String,
        progress: @Sendable (DaisyLLMProgress.Stage) -> Void
    ) async throws -> ModelContainer {
        if let loaded, loaded.path == path { return loaded.container }
        loaded = nil
        Memory.clearCache()
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("config.json").path) else {
            throw DaisyLLMFailure.modelNotFound(path: path)
        }
        progress(.loadingModel)
        do {
            // The factory itself rather than the registry lookup, so linking
            // MLXLLM is not left to the dead-code stripper's mercy.
            let container = try await LLMModelFactory.shared.loadContainer(
                from: directory, using: TransformersTokenizerLoader())
            loaded = Loaded(path: path, container: container)
            return container
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DaisyLLMFailure.modelUnreadable(detail: String(describing: error))
        }
    }

    /// Puts the request's adapter on the loaded model, or takes the last
    /// one off: a summary never runs through Bloom's LoRA.
    private func setAdapter(_ path: String?, on container: ModelContainer) async throws {
        guard loaded?.adapterPath != path else { return }
        if let old = loaded?.adapter {
            await container.perform { context in context.model.unload(adapter: old) }
            loaded?.adapter = nil
            loaded?.adapterPath = nil
        }
        guard let path else { return }
        let adapter: any ModelAdapter
        do {
            adapter = try LoRAContainer.from(directory: URL(fileURLWithPath: path, isDirectory: true))
        } catch {
            throw DaisyLLMFailure.modelUnreadable(detail: "adapter: \(error)")
        }
        try await container.perform { context in try context.model.load(adapter: adapter) }
        loaded?.adapter = adapter
        loaded?.adapterPath = path
    }

    /// Built once per loaded model: it walks the whole vocabulary.
    private func grammarTokenizer(for container: ModelContainer) async throws -> GrammarTokenizer {
        if let cached = loaded?.grammarTokenizer { return cached }
        let tokenizer = try await container.perform { context in
            let vocab = TokenizerVocabExtractor.extractForGrammar(from: context.tokenizer)
            return try GrammarTokenizer(
                vocab: vocab.vocab, vocabType: vocab.vocabType,
                eosTokenId: Int32(context.tokenizer.eosTokenId ?? 0))
        }
        loaded?.grammarTokenizer = tokenizer
        return tokenizer
    }

    private static func respond(
        to request: DaisyLLMRequest,
        context: ModelContext,
        grammarTokenizer: GrammarTokenizer?,
        progress: @escaping @Sendable (DaisyLLMProgress.Stage) -> Void
    ) async throws -> Outcome {
        if request.completion == true {
            return try await complete(request: request, context: context, progress: progress)
        }
        // Qwen 3.5 thinks first unless the template is told not to; Daisy
        // wants the summary straight away (spike: the answer opens with JSON).
        let input = try await context.processor.prepare(input: UserInput(
            chat: [.system(request.systemPrompt), .user(request.userPrompt)],
            additionalContext: ["enable_thinking": false]))
        let promptTokens = input.text.tokens.size
        if let limit = request.limits.maxPromptTokens, promptTokens > limit {
            throw DaisyLLMFailure.promptTooLong(tokens: promptTokens, limit: limit)
        }
        // MLX reports per chunk only for prompts longer than one chunk and
        // never the last token, so the start and the end are sent here too:
        // the client counts any progress as «the helper has started».
        progress(.reading(processed: 0, total: promptTokens))
        let prefill = PrefillParameters(
            stepSize: request.limits.prefillStepSize ?? defaultPrefillStepSize,
            progress: { processed, total in progress(.reading(processed: processed, total: total)) })
        let maxTokens = request.limits.maxOutputTokens

        guard let schema = request.jsonSchema, let grammarTokenizer else {
            return try await free(
                input: input, promptTokens: promptTokens, context: context,
                maxTokens: maxTokens, prefill: prefill, progress: progress)
        }

        let constraint: GrammarConstraint
        do {
            constraint = try GrammarConstraint(
                tokenizer: grammarTokenizer, jsonSchema: schema,
                fastForward: true, hostTokenizer: context.tokenizer)
        } catch GrammarError.invalidJSONSchema(let message) {
            throw DaisyLLMFailure.invalidSchema(detail: message)
        } catch {
            throw DaisyLLMFailure.invalidSchema(detail: String(describing: error))
        }
        // Near the end of the budget the loop steers towards closing the
        // JSON instead of cutting it off — the reserves MLXFoundationModels
        // uses for the same loop.
        let structural = CompletionReserve.estimate(schemaJSON: schema, tokenizer: context.tokenizer)
        let completionReserve = min(max(structural * 3, maxTokens / 4), maxTokens)
        let hardReserve = min(structural * 8, maxTokens)
        let closing = ClosingTokenBias.compute(tokenizer: context.tokenizer, eosTokenId: context.tokenizer.eosTokenId)
        let whitespace = WhitespaceTokenBias.compute(tokenizer: context.tokenizer)

        let clock = ContinuousClock()
        let start = clock.now
        var firstText: ContinuousClock.Instant?
        var text = ""
        var pieces = 0
        let outputTokens: Int
        do {
            outputTokens = try GuidedGenerationLoop.run(
                input: input, context: context, constraint: constraint,
                maxTokens: maxTokens, vocabSize: grammarTokenizer.vocabSize,
                completionReserve: completionReserve, hardReserve: hardReserve,
                closingBias: closing, whitespaceBias: whitespace.bias,
                whitespaceTokenIDs: whitespace.tokenIDs, prefill: prefill
            ) { delta in
                if firstText == nil {
                    firstText = clock.now
                    progress(.reading(processed: promptTokens, total: promptTokens))
                }
                text += delta
                pieces += 1
                if pieces % 16 == 0 { progress(.writing(tokens: pieces)) }
                return !Task.isCancelled
            }
        } catch GuidedGenerationError.incompleteOutput {
            throw DaisyLLMFailure.outputIncomplete(tokens: maxTokens)
        } catch GuidedGenerationError.prematureEOS {
            throw DaisyLLMFailure.engine(detail: "the model stopped before the JSON was complete")
        }
        try Task.checkCancellation()
        let end = clock.now
        let firstAt = firstText ?? end
        return Outcome(
            text: text, promptTokens: promptTokens, outputTokens: outputTokens,
            // Up to the first piece of the answer: reading plus one token.
            promptSeconds: seconds(firstAt - start), generateSeconds: seconds(end - firstAt))
    }

    /// Bloom's way (`completion`): the prompt as it is, no template, the
    /// most likely token each step, and only the first line of the answer
    /// — what `mlx_lm.generate` did in scripts/bloom/bloom3_infer.py.
    private static func complete(
        request: DaisyLLMRequest,
        context: ModelContext,
        progress: @escaping @Sendable (DaisyLLMProgress.Stage) -> Void
    ) async throws -> Outcome {
        let tokens = context.tokenizer.encode(text: request.userPrompt, addSpecialTokens: false)
        if let limit = request.limits.maxPromptTokens, tokens.count > limit {
            throw DaisyLLMFailure.promptTooLong(tokens: tokens.count, limit: limit)
        }
        progress(.reading(processed: 0, total: tokens.count))
        let input = LMInput(tokens: MLXArray(tokens))
        let parameters = GenerateParameters(maxTokens: request.limits.maxOutputTokens, temperature: 0)
        let stream = try MLXLMCommon.generate(input: input, parameters: parameters, context: context)
        var text = ""
        var pieces = 0
        var info: GenerateCompletionInfo?
        let clock = ContinuousClock()
        let start = clock.now
        var firstAt: ContinuousClock.Instant?
        for await item in stream {
            switch item {
            case .chunk(let piece):
                if firstAt == nil {
                    firstAt = clock.now
                    progress(.reading(processed: tokens.count, total: tokens.count))
                }
                text += piece
                pieces += 1
            case .info(let completion):
                info = completion
            default:
                break
            }
            if text.contains("\n") { break }
        }
        try Task.checkCancellation()
        let end = clock.now
        let line = text.split(separator: "\n", omittingEmptySubsequences: false).first.map(String.init) ?? text
        return Outcome(
            text: line.trimmingCharacters(in: .whitespaces),
            promptTokens: info?.promptTokenCount ?? tokens.count,
            outputTokens: info?.generationTokenCount ?? pieces,
            promptSeconds: seconds((firstAt ?? end) - start),
            generateSeconds: seconds(end - (firstAt ?? end)))
    }

    /// Without a schema: the spike's sampling, temperature 0.4.
    private static func free(
        input: consuming LMInput,
        promptTokens: Int,
        context: ModelContext,
        maxTokens: Int,
        prefill: PrefillParameters,
        progress: @escaping @Sendable (DaisyLLMProgress.Stage) -> Void
    ) async throws -> Outcome {
        let parameters = GenerateParameters(maxTokens: maxTokens, temperature: 0.4, prefill: prefill)
        let stream = try MLXLMCommon.generate(input: input, parameters: parameters, context: context)
        var text = ""
        var pieces = 0
        var info: GenerateCompletionInfo?
        for await item in stream {
            switch item {
            case .chunk(let piece):
                if pieces == 0 { progress(.reading(processed: promptTokens, total: promptTokens)) }
                text += piece
                pieces += 1
                if pieces % 16 == 0 { progress(.writing(tokens: pieces)) }
            case .info(let completion):
                info = completion
            default:
                break
            }
        }
        try Task.checkCancellation()
        guard let info else { throw DaisyLLMFailure.engine(detail: "generation ended without its statistics") }
        if info.stopReason == .length { throw DaisyLLMFailure.outputIncomplete(tokens: maxTokens) }
        return Outcome(
            text: text, promptTokens: info.promptTokenCount, outputTokens: info.generationTokenCount,
            promptSeconds: info.promptTime, generateSeconds: info.generateTime)
    }

    private static func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        seconds(ContinuousClock.now - start)
    }
}
