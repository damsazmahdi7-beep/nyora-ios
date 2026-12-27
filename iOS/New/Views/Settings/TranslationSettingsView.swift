//
//  TranslationSettingsView.swift
//  Nyora (iOS)
//
//  Dedicated settings screen for the AI page-translation feature. Mirrors the
//  macApp: pick an engine (Google / Apple Intelligence / Custom BYOK), configure
//  an OpenAI-compatible endpoint when BYOK, toggle post-MT Apple Intelligence
//  refinement, and choose source/target languages.
//

import SwiftUI

struct TranslationSettingsView: View {
    private let controller = TranslationController.shared

    @State private var enabled = TranslationController.shared.enabled
    @State private var engine = TranslationController.shared.engine
    @State private var targetLanguage = TranslationController.shared.targetLanguage
    @State private var sourceLanguage = TranslationController.shared.sourceLanguage
    @State private var useAppleIntelligence = TranslationController.shared.useAppleIntelligence

    @State private var persistent = TranslationController.shared.persistentCache
    @State private var pretranslate = TranslationController.shared.pretranslate
    @State private var colloquial = TranslationController.shared.colloquialPersian
    @State private var glossary = TranslationController.shared.nameGlossary
    @State private var confirmClear = false

    @State private var byokEndpoint = TranslationController.shared.byokEndpoint
    @State private var byokApiKey = TranslationController.shared.byokApiKey
    @State private var byokModel = TranslationController.shared.byokModel

    @State private var appleStatus = AppleIntelligenceRefiner.shared.statusText
    @State private var appleReady = AppleIntelligenceRefiner.shared.isReady

    private var targetLanguages: [String] {
        TranslationConfig.supportedLanguages.filter { $0 != "AUTO" }
    }

    var body: some View {
        List {
            Section {
                Toggle("Translate pages", isOn: $enabled)
                    .onChange(of: enabled) { controller.enabled = $0 }
            } footer: {
                Text("Detect text in manga pages, then translate and overlay it in your reading language.")
            }

            Section {
                Picker("Engine", selection: $engine) {
                    ForEach(TranslationEngine.allCases) { e in
                        Text(e.displayName).tag(e)
                    }
                }
                .onChange(of: engine) { controller.engine = $0 }
            } header: {
                Text("Engine")
            } footer: {
                Text(engineFooter)
            }

            if engine == .byok {
                Section {
                    HStack {
                        Text("API Endpoint")
                        Spacer()
                        TextField("https://api.openai.com/v1", text: $byokEndpoint)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .keyboardType(.URL)
                            .onChange(of: byokEndpoint) { controller.byokEndpoint = $0 }
                    }
                    HStack {
                        Text("API Key")
                        Spacer()
                        SecureField("sk-…", text: $byokApiKey)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .onChange(of: byokApiKey) { controller.byokApiKey = $0 }
                    }
                    HStack {
                        Text("Model")
                        Spacer()
                        TextField("gpt-4o-mini", text: $byokModel)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .onChange(of: byokModel) { controller.byokModel = $0 }
                    }
                } header: {
                    Text("Custom API (OpenAI-compatible)")
                } footer: {
                    if !byokEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       AIEndpointPolicy.chatCompletionsURL(baseURL: byokEndpoint) == nil {
                        Text("Use HTTPS. HTTP is allowed only for localhost, 127.0.0.1, or ::1.")
                            .foregroundStyle(.red)
                    } else {
                        Text("OCR text and recent dialogue are sent only to the configured API. Any OpenAI-compatible /chat/completions endpoint (OpenAI, Groq, Mistral, Together, Ollama, LM Studio, …). Your key is stored in this device’s Keychain only. HTTPS is required except for local loopback models.")
                    }
                }
            }

            if engine == .appleIntelligence {
                Section {
                    HStack {
                        Text("Availability")
                        Spacer()
                        Text(appleStatus)
                            .foregroundStyle(appleReady ? .green : .secondary)
                    }
                } footer: {
                    if !appleReady {
                        Text("Apple Intelligence requires iOS 26 or later on a supported device with Apple Intelligence enabled. Translation will fall back to Google until it's available.")
                    } else {
                        Text(targetLanguage == "Persian" ? "Persian falls back to Google." : "Translation runs entirely on-device — no API key, no network.")
                    }
                }
            }

            Section {
                Toggle("Refine with Apple Intelligence", isOn: $useAppleIntelligence)
                    .disabled(!appleReady || targetLanguage == "Persian")
                    .onChange(of: useAppleIntelligence) { controller.useAppleIntelligence = $0 }
            } footer: {
                if targetLanguage == "Persian" {
                    Text("Apple Intelligence is not used for Persian. Choose Google or a custom API.")
                } else if appleReady {
                    Text("After translating, rewrite each line on-device for more natural, concise speech-bubble wording.")
                } else {
                    Text("Post-translation on-device polish. Requires iOS 26+ with Apple Intelligence enabled.")
                }
            }

            Section {
                Picker("Translate to", selection: $targetLanguage) {
                    ForEach(targetLanguages, id: \.self) { lang in
                        Text(lang == "Persian" ? "فارسی (Persian)" : lang).tag(lang)
                    }
                }
                .onChange(of: targetLanguage) { controller.targetLanguage = $0 }

                Picker("Source language", selection: $sourceLanguage) {
                    ForEach(TranslationConfig.supportedLanguages.filter { $0 != "Persian" }, id: \.self) { lang in
                        Text(lang == "AUTO" ? "Auto-detect" : lang).tag(lang)
                    }
                }
                .onChange(of: sourceLanguage) { controller.sourceLanguage = $0 }
            } header: {
                Text("Languages")
            }

            Section {
                Toggle("Save translations on device", isOn: $persistent)
                    .onChange(of: persistent) { controller.persistentCache = $0 }
                Toggle("Pretranslate upcoming pages", isOn: $pretranslate)
                    .onChange(of: pretranslate) { controller.pretranslate = $0 }
                Button("Clear translations and character memory", role: .destructive) {
                    confirmClear = true
                }
            } header: {
                Text("Speed and storage")
            } footer: {
                Text("Saved translations can be reused offline when page images are available. Prefetch is optional and may increase API usage and data costs. Clearing removes saved translations and learned names, not your manually entered glossary.")
            }

            if targetLanguage == "Persian" {
                Section {
                    Toggle("Conversational Persian", isOn: $colloquial)
                        .onChange(of: colloquial) { controller.colloquialPersian = $0 }
                    TextEditor(text: $glossary)
                        .frame(minHeight: 92)
                        .textInputAutocapitalization(.never)
                    Button("Save name glossary") { controller.nameGlossary = glossary }
                } header: {
                    Text("Persian • فارسی")
                } footer: {
                    Text("Custom AI uses conversational or written Persian and remembers character names by series. Enter one name per line, e.g. Naruto=ناروتو. Google uses its own translation style.")
                }
            }
        }
        .confirmationDialog("Clear saved translations?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { Task { await controller.clearTranslationCache() } }
        }
        .navigationTitle("Translation")
        .onAppear {
            AppleIntelligenceRefiner.shared.refreshAvailability()
            appleStatus = AppleIntelligenceRefiner.shared.statusText
            appleReady = AppleIntelligenceRefiner.shared.isReady
        }
    }

    private var engineFooter: String {
        switch engine {
        case .google:
            return "Fast machine translation using Google’s unofficial endpoint. No key required; internet access is necessary."
        case .appleIntelligence:
            return targetLanguage == "Persian" ? "Persian will use Google instead. For conversational Persian, choose Custom (API key)." : "On-device translation with Apple Intelligence. Private and free; requires iOS 26+."
        case .byok:
            return "Use your own large-language-model API for the highest-quality, context-aware translation."
        }
    }
}
