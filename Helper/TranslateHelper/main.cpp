// MiscKit 本地翻译 helper：独立进程加载 GGUF 模型，通过逐行 JSON 与启动器通信。
// 启动器结束该进程即可释放模型占用的内存与 Metal 资源；本进程不访问网络。

#include "llama.h"
#include "chat.h"
#include "nlohmann/json.hpp"

#include <atomic>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <random>
#include <string>
#include <vector>

namespace {
std::atomic<bool> g_cancel { false };
volatile std::sig_atomic_t g_signalCancel = 0;

void handleCancel(int) {
    g_signalCancel = 1;
}

bool cancelRequested() {
    return g_signalCancel != 0 || g_cancel.load(std::memory_order_relaxed);
}

void emit(const nlohmann::json & payload) {
    std::cout << payload.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace) << '\n';
    std::cout.flush();
}

std::string argumentValue(int argc, char ** argv, const std::string & key, const std::string & fallback) {
    for (int i = 1; i + 1 < argc; ++i) {
        if (key == argv[i]) { return argv[i + 1]; }
    }
    return fallback;
}
} // namespace

int main(int argc, char ** argv) {
    std::signal(SIGPIPE, SIG_IGN);
    struct sigaction action {};
    action.sa_handler = handleCancel;
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_RESTART;
    sigaction(SIGUSR1, &action, nullptr);

    const std::string modelPath = argumentValue(argc, argv, "--model", "");
    const int threads = std::max(1, std::atoi(argumentValue(argc, argv, "--threads", "4").c_str()));
    if (modelPath.empty()) {
        emit({{"type", "fatal"}, {"message", "missing --model"}});
        return 2;
    }

    llama_log_set([](enum ggml_log_level level, const char * text, void *) {
        if (level >= GGML_LOG_LEVEL_ERROR) {
            std::fputs(text, stderr);
        }
    }, nullptr);

    llama_backend_init();
    llama_model_params modelParams = llama_model_default_params();
    modelParams.n_gpu_layers = 99;
    llama_model * model = llama_model_load_from_file(modelPath.c_str(), modelParams);
    if (!model) {
        emit({{"type", "fatal"}, {"message", "unable to load model"}});
        llama_backend_free();
        return 3;
    }

    // 上下文按需创建：KV cache 是 helper 里最大的一块内存（约 64 KB/token，
    // 8192 就是 512 MB），而绝大多数请求只有一两百 token。这里按请求实际需要的
    // prompt + max_tokens 向上取整到 1024/2048/4096/8192 四档，短句只建 1024 档
    // （约 64 MB），长文才升到 8192；档位变化时释放旧上下文重建。
    constexpr int kMaxContext = 8192;
    const int kContextSteps[] = {1024, 2048, 4096, 8192};
    auto contextStepFor = [&](int needed) -> int {
        for (int step : kContextSteps) {
            if (step >= needed) { return step; }
        }
        return kMaxContext;
    };
    llama_context * ctx = nullptr;
    int ctxSize = 0;
    auto ensureContext = [&](int wanted) -> bool {
        if (ctx && ctxSize == wanted) { return true; }
        if (ctx) {
            llama_free(ctx);
            ctx = nullptr;
            ctxSize = 0;
        }
        llama_context_params ctxParams = llama_context_default_params();
        ctxParams.n_ctx = static_cast<uint32_t>(wanted);
        // n_batch 与 n_ctx 同档：一次 llama_decode 能放下整段 prompt；
        // 实际计算图由 n_ubatch 限定，不会因 n_batch 变大而多占内存。
        ctxParams.n_batch = static_cast<uint32_t>(wanted);
        ctxParams.n_ubatch = 512;
        ctxParams.n_threads = threads;
        ctxParams.n_threads_batch = threads;
        ctx = llama_init_from_model(model, ctxParams);
        if (!ctx) { return false; }
        ctxSize = wanted;
        return true;
    };

    const llama_vocab * vocab = llama_model_get_vocab(model);
    const int nVocab = llama_vocab_n_tokens(vocab);
    common_chat_templates_ptr templates;
    try {
        templates = common_chat_templates_init(model, "");
    } catch (...) {
        emit({{"type", "fatal"}, {"message", "missing chat template"}});
        llama_model_free(model);
        llama_backend_free();
        return 5;
    }

    // 启动时先建好最小档（1024，约 64 MB KV）：短句是绝大多数请求，首个 token 不必再等建
    // 上下文；需要更大档位时在请求里临时升级，旧上下文随之释放。
    if (!ensureContext(kContextSteps[0])) {
        emit({{"type", "fatal"}, {"message", "unable to create context"}});
        llama_model_free(model);
        llama_backend_free();
        return 4;
    }

    emit({{"type", "ready"}, {"context", kMaxContext}});

    std::string line;
    while (std::getline(std::cin, line)) {
        if (line.empty()) { continue; }
        g_signalCancel = 0;
        g_cancel.store(false);

        nlohmann::json request;
        try {
            request = nlohmann::json::parse(line);
        } catch (...) {
            emit({{"type", "error"}, {"id", -1}, {"message", "invalid json"}});
            continue;
        }
        const int id = request.value("id", -1);
        const std::string promptText = request.value("prompt", "");
        int maxTokens = request.value("max_tokens", 2048);
        if (promptText.empty() || id < 0) {
            emit({{"type", "error"}, {"id", id}, {"message", "invalid request"}});
            continue;
        }

        try {
            common_chat_templates_inputs inputs;
            common_chat_msg msg;
            msg.role = "user";
            msg.content = promptText;
            inputs.messages = { msg };
            inputs.add_generation_prompt = true;
            inputs.use_jinja = true;
            inputs.enable_thinking = false;
            const common_chat_params chat = common_chat_templates_apply(templates.get(), inputs);
            const std::string prompt = chat.prompt.str();

            const int promptCapacity = -llama_tokenize(vocab, prompt.c_str(), prompt.size(),
                                                       nullptr, 0, false, true);
            if (promptCapacity <= 0) {
                emit({{"type", "error"}, {"id", id}, {"message", "tokenize failed"}});
                continue;
            }
            std::vector<llama_token> tokens(static_cast<size_t>(promptCapacity));
            const int nPrompt = llama_tokenize(vocab, prompt.c_str(), prompt.size(),
                                               tokens.data(), static_cast<int32_t>(tokens.size()),
                                               false, true);
            if (nPrompt < 0) {
                emit({{"type", "error"}, {"id", id}, {"message", "tokenize failed"}});
                continue;
            }
            tokens.resize(static_cast<size_t>(nPrompt));
            const int available = kMaxContext - nPrompt - 1;
            if (available < 32) {
                emit({{"type", "error"}, {"id", id}, {"message", "prompt too long"}});
                continue;
            }
            maxTokens = std::min(maxTokens, std::min(available, 4096));

            // prompt 与生成最多占 nPrompt + maxTokens 个位置。
            if (!ensureContext(contextStepFor(nPrompt + maxTokens))) {
                emit({{"type", "error"}, {"id", id}, {"message", "decode failed"}});
                continue;
            }

            llama_memory_clear(llama_get_memory(ctx), true);
            llama_sampler * sampler = llama_sampler_chain_init(llama_sampler_chain_default_params());
            llama_sampler_chain_add(sampler, llama_sampler_init_penalties(
                nVocab, 64, 1.05f, 0.0f, 0.0f));
            llama_sampler_chain_add(sampler, llama_sampler_init_top_k(20));
            llama_sampler_chain_add(sampler, llama_sampler_init_top_p(0.6f, 1));
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.7f));
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(
                static_cast<uint32_t>(42 + id)));

            bool failed = false;
            bool cancelled = false;
            if (cancelRequested()) {
                cancelled = true;
            } else {
                llama_batch batch = llama_batch_get_one(tokens.data(), nPrompt);
                if (llama_decode(ctx, batch) != 0) {
                    failed = true;
                }
            }

            std::string output;
            llama_token token = 0;
            if (!failed && !cancelled) {
                token = llama_sampler_sample(sampler, ctx, -1);
            }
            for (int step = 0; step < maxTokens && !failed && !cancelled; ++step) {
                if (cancelRequested()) { cancelled = true; break; }
                if (llama_vocab_is_eog(vocab, token)) { break; }
                char buffer[256];
                const int pieceLength = llama_token_to_piece(vocab, token, buffer,
                                                              sizeof(buffer), 0, false);
                if (pieceLength > 0) {
                    const std::string piece(buffer, static_cast<size_t>(pieceLength));
                    output += piece;
                    emit({{"type", "delta"}, {"id", id}, {"text", piece}});
                }
                if (step + 1 >= maxTokens) { break; }
                if (cancelRequested()) { cancelled = true; break; }
                llama_batch next = llama_batch_get_one(&token, 1);
                if (llama_decode(ctx, next) != 0) {
                    failed = true;
                    break;
                }
                token = llama_sampler_sample(sampler, ctx, -1);
            }

            llama_sampler_free(sampler);
            if (cancelled) {
                emit({{"type", "cancelled"}, {"id", id}});
            } else if (failed) {
                emit({{"type", "error"}, {"id", id}, {"message", "decode failed"}});
            } else {
                emit({{"type", "done"}, {"id", id}, {"text", output}});
            }
        } catch (const std::exception & error) {
            emit({{"type", "error"}, {"id", id}, {"message", error.what()}});
        } catch (...) {
            emit({{"type", "error"}, {"id", id}, {"message", "unknown error"}});
        }
    }

    if (ctx) { llama_free(ctx); }
    llama_model_free(model);
    llama_backend_free();
    return 0;
}
