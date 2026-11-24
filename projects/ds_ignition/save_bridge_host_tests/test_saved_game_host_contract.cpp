#include "xam/saved_game_host_contract.h"

#include <array>
#include <chrono>
#include <cstdint>
#include <filesystem>
#include <format>
#include <fstream>
#include <functional>
#include <iostream>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace {

using rex::xam::save_bridge::HostError;
using rex::xam::save_bridge::Request;
using rex::xam::save_bridge::Transaction;

int failures = 0;

void Check(bool condition, std::string_view message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << '\n';
    ++failures;
  }
}

template <typename T>
void CheckError(const std::expected<T, HostError> &result, HostError expected,
                std::string_view message) {
  Check(!result && result.error() == expected, message);
}

std::filesystem::path MakeTempRoot() {
  const auto ticks = static_cast<std::uint64_t>(
      std::chrono::steady_clock::now().time_since_epoch().count());
  std::filesystem::path root =
      std::filesystem::temp_directory_path() /
      std::format(
          "hleig-save-bridge-{}-{}", ticks,
          static_cast<unsigned long>(std::hash<std::string>{}(__FILE__)));
  std::filesystem::remove_all(root);
  std::filesystem::create_directories(root);
  return root;
}

Request ValidRequest(const std::filesystem::path &root) {
  Request request;
  request.user_index = 0;
  request.local_xuid = 0xB13EBABEBABEBABE;
  request.owner_xuid = request.local_xuid;
  request.device_id = 1;
  request.title_id = 0x58410A7B;
  request.content_type = 1;
  request.root_name = "savedrive";
  request.package_name = "SaveGame";
  request.inner_name = "vt3_save.bin";
  request.user_data_root = root;
  return request;
}

std::vector<std::uint8_t> Header() {
  std::vector<std::uint8_t> bytes(rex::xam::save_bridge::kSavedGameHeaderSize);
  for (std::size_t i = 0; i < bytes.size(); ++i) {
    bytes[i] = static_cast<std::uint8_t>((i * 17 + 3) & 0xFF);
  }
  return bytes;
}

std::vector<std::uint8_t> Payload(std::uint8_t seed) {
  std::vector<std::uint8_t> bytes(2048);
  for (std::size_t i = 0; i < bytes.size(); ++i) {
    bytes[i] = static_cast<std::uint8_t>((i * 13 + seed) & 0xFF);
  }
  return bytes;
}

void TestValidation(const std::filesystem::path &temp_root) {
  auto valid = rex::xam::save_bridge::Validate(ValidRequest(temp_root));
  Check(valid.has_value(), "valid saved-game request is accepted");

  Request request = ValidRequest(temp_root);
  request.user_index = 1;
  CheckError(rex::xam::save_bridge::Validate(request), HostError::kInvalidUser,
             "user 1 is rejected");

  request = ValidRequest(temp_root);
  request.owner_xuid = request.local_xuid + 1;
  CheckError(rex::xam::save_bridge::Validate(request), HostError::kInvalidOwner,
             "foreign owner is rejected");

  request = ValidRequest(temp_root);
  request.title_id = 0x12345678;
  CheckError(rex::xam::save_bridge::Validate(request), HostError::kInvalidTitle,
             "foreign title is rejected");

  request = ValidRequest(temp_root);
  request.content_type = 2;
  CheckError(rex::xam::save_bridge::Validate(request),
             HostError::kInvalidContentType, "non-saved-game type is rejected");

  request = ValidRequest(temp_root);
  request.device_id = 2;
  CheckError(rex::xam::save_bridge::Validate(request),
             HostError::kInvalidDevice, "ODD/device 2 is rejected");

  request = ValidRequest(temp_root);
  request.root_name = "savedrive:\\..";
  CheckError(rex::xam::save_bridge::Validate(request),
             HostError::kInvalidRootName, "root path traversal is rejected");

  request = ValidRequest(temp_root);
  request.package_name = "../SaveGame";
  CheckError(rex::xam::save_bridge::Validate(request),
             HostError::kInvalidPackageName,
             "foreign package path is rejected");

  request = ValidRequest(temp_root);
  request.inner_name = "../vt3_save.bin";
  CheckError(rex::xam::save_bridge::Validate(request),
             HostError::kInvalidInnerName, "inner path traversal is rejected");
}

void TestWriteAndAsyncPolicy() {
  const std::array<std::uint8_t, 4> bytes{1, 2, 3, 4};
  auto exact = rex::xam::save_bridge::WriteExact(
      bytes, [](std::span<const std::uint8_t> input) {
        return static_cast<std::ptrdiff_t>(input.size());
      });
  Check(exact.has_value(), "exact writer is accepted");

  auto short_write = rex::xam::save_bridge::WriteExact(
      bytes, [](std::span<const std::uint8_t> input) {
        return static_cast<std::ptrdiff_t>(input.size() - 1);
      });
  CheckError(short_write, HostError::kShortWrite, "short writer is rejected");

  Check(rex::xam::save_bridge::AsyncReturn(false, 87) == 87,
        "synchronous host operation does not return 997");
  Check(rex::xam::save_bridge::AsyncReturn(true, 0) == 997,
        "genuine pending operation returns 997");
}

void TestTransaction(const std::filesystem::path &temp_root) {
  auto valid = rex::xam::save_bridge::Validate(ValidRequest(temp_root));
  Check(valid.has_value(), "transaction has validated paths");
  if (!valid) {
    return;
  }

  const auto header = Header();
  auto begun = Transaction::Begin(*valid, header, false);
  Check(begun.has_value(), "transaction begins");
  if (!begun) {
    return;
  }

  Transaction transaction = std::move(*begun);
  Check(std::filesystem::is_directory(transaction.staged_package()),
        "staging package exists");
  Check(!std::filesystem::exists(transaction.final_package()),
        "final package is hidden before commit");
  Check(std::filesystem::file_size(transaction.staged_header()) ==
            rex::xam::save_bridge::kSavedGameHeaderSize,
        "staged header is exactly 0x148");

  CheckError(transaction.Finalize(0), HostError::kPayloadMissing,
             "header-only transaction fails");

  const auto payload = Payload(0x31);
  auto written = transaction.WritePayload(payload);
  Check(written.has_value(), "complete payload writes");
  CheckError(transaction.Finalize(1), HostError::kOpenHandle,
             "close with an open handle fails");
  Check(std::filesystem::is_directory(transaction.staged_package()),
        "open-handle failure keeps staging for recovery");
  auto finalized = transaction.Finalize(0);
  if (!finalized) {
    std::cerr << "finalize error: "
              << rex::xam::save_bridge::HostErrorName(finalized.error())
              << '\n';
  }
  Check(finalized.has_value(), "payload transaction commits");
  Check(!std::filesystem::exists(transaction.staged_package()),
        "staging package is renamed away");
  Check(std::filesystem::is_directory(transaction.final_package()),
        "final package is published");
  Check(std::filesystem::file_size(transaction.final_package() /
                                   "vt3_save.bin") == payload.size(),
        "final payload size matches the guest write");
  Check(std::filesystem::file_size(transaction.final_header()) ==
            rex::xam::save_bridge::kSavedGameHeaderSize,
        "final header is exactly 0x148");

  auto replacement = Transaction::Begin(*valid, header, true);
  Check(replacement.has_value(), "replacement transaction begins");
  if (!replacement) {
    return;
  }
  Transaction replace = std::move(*replacement);
  const auto replacement_payload = Payload(0xA4);
  Check(replace.WritePayload(replacement_payload).has_value(),
        "replacement payload writes to staging");
  const auto old_payload = Payload(0x31);
  std::ifstream old_file(transaction.final_package() / "vt3_save.bin",
                         std::ios::binary);
  std::vector<std::uint8_t> observed_old(old_payload.size());
  old_file.read(reinterpret_cast<char *>(observed_old.data()),
                static_cast<std::streamsize>(observed_old.size()));
  old_file.close();
  Check(observed_old == old_payload,
        "old package stays visible before replacement commit");
  Check(replace.Finalize(0).has_value(), "replacement transaction commits");
  std::ifstream new_file(transaction.final_package() / "vt3_save.bin",
                         std::ios::binary);
  std::vector<std::uint8_t> observed_new(replacement_payload.size());
  new_file.read(reinterpret_cast<char *>(observed_new.data()),
                static_cast<std::streamsize>(observed_new.size()));
  Check(observed_new == replacement_payload,
        "replacement payload is published");
}

void TestHeaderSize(const std::filesystem::path &temp_root) {
  auto valid = rex::xam::save_bridge::Validate(ValidRequest(temp_root));
  Check(valid.has_value(), "header-size request resolves");
  if (!valid) {
    return;
  }
  const std::array<std::uint8_t, 0x147> short_header{};
  CheckError(Transaction::Begin(*valid, short_header, false),
             HostError::kHeaderSize, "short header is rejected before staging");
}

} // namespace

int main() {
  const std::filesystem::path temp_root = MakeTempRoot();
  TestValidation(temp_root);
  TestWriteAndAsyncPolicy();
  TestTransaction(temp_root);
  TestHeaderSize(temp_root);
  std::filesystem::remove_all(temp_root);

  if (failures != 0) {
    std::cerr << failures << " test(s) failed\n";
    return 1;
  }
  std::cout << "saved-game host contract tests passed\n";
  return 0;
}
