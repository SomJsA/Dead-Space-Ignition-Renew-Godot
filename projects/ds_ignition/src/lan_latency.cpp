#include "lan_latency.h"

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

#include <algorithm>
#include <array>
#include <mutex>
#include <random>
#include <thread>

namespace ds_ignition::lan {
namespace {

using Clock = std::chrono::steady_clock;
using namespace std::chrono_literals;
constexpr auto kProbePeriod = 500ms;
constexpr auto kStaleAfter = 2s;
constexpr std::array<uint8_t, 4> kMagic = {'H', 'L', 'R', 1};
constexpr uint8_t kPing = 1, kPong = 2;
using Packet = std::array<uint8_t, 13>;

#ifdef _WIN32
using Socket = SOCKET;
constexpr Socket kInvalid = INVALID_SOCKET;
#else
using Socket = int;
constexpr Socket kInvalid = -1;
#endif

struct SocketSession {
  Socket socket = kInvalid;
#ifdef _WIN32
  WSADATA startup{};
  const bool ready = WSAStartup(MAKEWORD(2, 2), &startup) == 0;
#else
  const bool ready = true;
#endif

  ~SocketSession() {
#ifdef _WIN32
    if (socket != kInvalid) closesocket(socket);
    if (ready) WSACleanup();
#else
    if (socket != kInvalid) close(socket);
#endif
  }
};

bool Address(const std::string& text, uint16_t port, sockaddr_in& address) {
  address.sin_family = AF_INET;
  address.sin_port = htons(port);
  return port && inet_pton(AF_INET, text.c_str(), &address.sin_addr) == 1 &&
         address.sin_addr.s_addr != htonl(INADDR_BROADCAST) &&
         (ntohl(address.sin_addr.s_addr) & 0xF0000000u) != 0xE0000000u;
}

Packet Request(uint64_t nonce) {
  Packet packet{};
  std::ranges::copy(kMagic, packet.begin());
  packet[4] = kPing;
  for (size_t byte = 0; byte < 8; ++byte) {
    packet[5 + byte] = static_cast<uint8_t>(nonce >> ((7 - byte) * 8));
  }
  return packet;
}

bool Readable(Socket socket) {
  fd_set set;
  FD_ZERO(&set);
#ifndef _WIN32
  if (socket >= FD_SETSIZE) return false;
#endif
  FD_SET(socket, &set);
  timeval timeout{0, 50'000};
#ifdef _WIN32
  return select(0, &set, nullptr, nullptr, &timeout) > 0;
#else
  return select(socket + 1, &set, nullptr, nullptr, &timeout) > 0;
#endif
}

}  // namespace

struct LatencyProbe::State {
  mutable std::mutex mutex;
  LatencySample sample;
  std::jthread worker;

  void Publish(LatencySample status) {
    std::lock_guard lock(mutex);
    sample = status;
  }

  void Run(std::stop_token stop, const std::string& listen, uint16_t local_port,
           const std::string& peer, uint16_t peer_port) {
    sockaddr_in own{}, other{};
    SocketSession session;
    if (!session.ready || !Address(listen, local_port, own) ||
        !Address(peer, peer_port, other) || other.sin_addr.s_addr == htonl(INADDR_ANY) ||
        (own.sin_port == other.sin_port && own.sin_addr.s_addr == other.sin_addr.s_addr)) {
      Publish({LinkState::kUnavailable});
      return;
    }
    const Socket socket = session.socket = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (socket == kInvalid ||
        bind(socket, reinterpret_cast<const sockaddr*>(&own), sizeof(own)) != 0 ||
        connect(socket, reinterpret_cast<const sockaddr*>(&other), sizeof(other)) != 0) {
      Publish({LinkState::kUnavailable});
      return;
    }
#ifndef _WIN32
    if (socket >= FD_SETSIZE) {
      Publish({LinkState::kUnavailable});
      return;
    }
#endif
    std::random_device random;
    uint64_t nonce = (static_cast<uint64_t>(random()) << 32) | random();
    constexpr size_t kHistory = kStaleAfter / kProbePeriod + 1;
    struct Pending {
      Packet request{};
      Clock::time_point sent{};
      bool active = false;
    };
    std::array<Pending, kHistory> pending{};
    size_t next_slot = 0;
    auto next_send = Clock::now();
    auto last_reply = next_send;
    auto newest_request = (Clock::time_point::min)();
    bool stale = false;
    while (!stop.stop_requested()) {
      const auto now = Clock::now();
      if (now - last_reply >= kStaleAfter && !stale) {
        Publish({LinkState::kTimedOut});
        stale = true;
      }
      if (now >= next_send) {
        auto request = Request(++nonce);
        if (send(socket, reinterpret_cast<const char*>(request.data()), static_cast<int>(request.size()), 0) ==
            static_cast<int>(request.size())) {
          pending[next_slot] = {request, now, true};
          next_slot = (next_slot + 1) % pending.size();
        }
        next_send = now + kProbePeriod;
      }
      if (!Readable(socket)) continue;

      // Read one byte more than the protocol length to reject invalid/truncated packets.
      std::array<uint8_t, Packet{}.size() + 1> received{};
      const auto length = recv(socket, reinterpret_cast<char*>(received.data()),
                               static_cast<int>(received.size()), 0);
      if (length != static_cast<int>(Packet{}.size()) ||
          !std::equal(kMagic.begin(), kMagic.end(), received.begin())) {
        continue;
      }
      if (received[4] == kPing) {
        received[4] = kPong;
        send(socket, reinterpret_cast<const char*>(received.data()), static_cast<int>(Packet{}.size()), 0);
        continue;
      }
      if (received[4] != kPong) continue;
      received[4] = kPing;
      const auto arrived = Clock::now();
      for (auto& entry : pending) {
        if (!entry.active || entry.sent <= newest_request || arrived - entry.sent >= kStaleAfter ||
            !std::equal(entry.request.begin(), entry.request.end(), received.begin())) {
          continue;
        }
        entry.active = false;
        newest_request = entry.sent;
        last_reply = arrived;
        stale = false;
        Publish({LinkState::kConnected, std::chrono::duration_cast<std::chrono::microseconds>(arrived - entry.sent)});
        break;
      }
    }
  }
};

LatencyProbe::LatencyProbe(std::string listen, uint16_t local_port, std::string peer, uint16_t peer_port)
    : state_(std::make_unique<State>()) {
  state_->worker = std::jthread([state = state_.get(), listen = std::move(listen), local_port,
                                 peer = std::move(peer), peer_port](std::stop_token stop) {
    try {
      state->Run(stop, listen, local_port, peer, peer_port);
    } catch (...) {
      state->Publish({LinkState::kUnavailable});
    }
  });
}

LatencyProbe::~LatencyProbe() = default;

LatencySample LatencyProbe::Read() const {
  std::lock_guard lock(state_->mutex);
  return state_->sample;
}

}  // namespace ds_ignition::lan
