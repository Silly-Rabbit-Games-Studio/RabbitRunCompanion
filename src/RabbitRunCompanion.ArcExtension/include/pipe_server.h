#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>

#include "companion_event.h"

#if defined(RABBITRUN_PIPE_TESTING)
enum class PipeServerTestPausePoint {
    ConnectPending,
    AfterConnectCancellationCompleted,
    Count,
};

void CompanionPipeTestPause(PipeServerTestPausePoint point) noexcept;
#endif

enum class CombatPipeMessageKind : std::uint8_t {
    Hello = 1,
    Agent = 2,
    CombatEvent = 3,
    Reset = 4,
    Closing = 5,
};

class CompanionPipeServer final {
public:
    static constexpr std::size_t NonceBytes = 32;
    static constexpr std::size_t MaximumFrameBytes = 65'536;

    CompanionPipeServer();
    CompanionPipeServer(std::wstring pipe_name, std::wstring nonce_path, std::string extension_version);
    CompanionPipeServer(const CompanionPipeServer&) = delete;
    CompanionPipeServer& operator=(const CompanionPipeServer&) = delete;
    ~CompanionPipeServer();

    bool Start() noexcept;
    void Stop() noexcept;
    bool Enqueue(const CompanionEvent& event) noexcept;
    std::size_t PendingCount() const noexcept;

    const std::wstring& PipeName() const noexcept;
    const std::wstring& NoncePath() const noexcept;
#if defined(RABBITRUN_PIPE_TESTING)
    bool ConnectedForTest() const noexcept;
#endif

private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
