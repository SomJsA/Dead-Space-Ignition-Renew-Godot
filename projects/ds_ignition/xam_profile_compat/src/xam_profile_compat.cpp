#include "ds_xam_profile_compat/xam_profile_compat.h"

#include <algorithm>
#include <format>
#include <limits>
#include <utility>

namespace ds::xam_profile_compat {

namespace {

constexpr std::uint32_t kProfileSourceNone = 0;
constexpr std::uint32_t kProfileSourceUser = 1;
constexpr std::uint32_t kProfileSourceTitle = 2;

bool IsTitleSpecificSetting(std::uint32_t setting_id) {
  return (setting_id & 0x3F00u) == 0x3F00u;
}

bool IsValidNotSetOwner(std::uint64_t owner_xuid) {
  return owner_xuid == 0 || owner_xuid == std::numeric_limits<std::uint64_t>::max();
}

}  // namespace

XamProfileCompat::XamProfileCompat(Config config) : config_(std::move(config)) {}

Status XamProfileCompat::ValidateConfig() const {
  if (config_.enable_xbox_live) {
    return Status::kInvalidArgument;
  }
  if (config_.user.user_index != kLocalUserIndex || config_.user.xuid == 0) {
    return Status::kInvalidArgument;
  }
  if (config_.user.name.empty() || config_.user.name.size() >= 16) {
    return Status::kInvalidArgument;
  }
  return Status::kSuccess;
}

Status XamProfileCompat::Start() {
  settings_.clear();
  selected_storage_.reset();
  signed_in_ = false;

  if (ValidateConfig() != Status::kSuccess) {
    state_ = State::kInvalidConfig;
    return Status::kInvalidArgument;
  }

  if (!config_.user.auto_sign_in_locally) {
    state_ = State::kReady;
    return Status::kNotLoggedOn;
  }

  signed_in_ = true;
  StorageSelection storage = SelectApplicationPrivateStorage();
  if (storage.status != Status::kSuccess) {
    state_ = State::kNoStorage;
    return storage.status;
  }

  selected_storage_ = std::move(storage.storage);
  state_ = State::kReady;
  return Status::kSuccess;
}

void XamProfileCompat::Stop() {
  settings_.clear();
  selected_storage_.reset();
  signed_in_ = false;
  state_ = State::kStopped;
}

bool XamProfileCompat::IsReadyForProfile() const {
  return signed_in_ && state_ != State::kStopped && state_ != State::kInvalidConfig;
}

bool XamProfileCompat::IsReadyForSaves() const {
  return IsReadyForProfile() && selected_storage_.has_value() &&
         selected_storage_->writable;
}

bool XamProfileCompat::IsLocalUser(std::uint32_t user_index) const {
  return user_index == config_.user.user_index;
}

SigninState XamProfileCompat::GetSigninState(std::uint32_t user_index,
                                             std::uint32_t user_index_any) const {
  if (!IsLocalUser(user_index) || user_index == user_index_any) {
    return SigninState::kNotSignedIn;
  }
  if (!signed_in_) {
    return SigninState::kNotSignedIn;
  }
  return SigninState::kSignedInLocally;
}

SigninInfo XamProfileCompat::GetSigninInfo(std::uint32_t user_index) const {
  if (!IsLocalUser(user_index)) {
    return {.status = Status::kNoSuchUser,
            .user_index = user_index,
            .xuid = 0,
            .signin_state = SigninState::kNotSignedIn,
            .name = {}};
  }
  if (!IsReadyForProfile()) {
    return {.status = Status::kNotLoggedOn,
            .user_index = user_index,
            .xuid = 0,
            .signin_state = SigninState::kNotSignedIn,
            .name = {}};
  }
  return {.status = Status::kSuccess,
          .user_index = user_index,
          .xuid = config_.user.xuid,
          .signin_state = SigninState::kSignedInLocally,
          .name = config_.user.name};
}

Status XamProfileCompat::GetXuid(std::uint32_t user_index, std::uint32_t type_mask,
                                 std::uint64_t& xuid) const {
  xuid = 0;
  if ((type_mask & ~0x7u) != 0) {
    return Status::kInvalidArgument;
  }
  if (!IsLocalUser(user_index)) {
    return Status::kNoSuchUser;
  }
  if (!IsReadyForProfile()) {
    return Status::kNotLoggedOn;
  }
  if ((type_mask & 0x3u) == 0) {
    return Status::kNotLoggedOn;
  }
  xuid = config_.user.xuid;
  return Status::kSuccess;
}

Status XamProfileCompat::CompleteSigninUi() {
  if (state_ == State::kInvalidConfig || state_ == State::kStopped) {
    return Status::kInvalidArgument;
  }
  signed_in_ = true;
  config_.user.auto_sign_in_locally = true;
  if (!selected_storage_) {
    StorageSelection selection = SelectApplicationPrivateStorage();
    if (selection.status != Status::kSuccess) {
      state_ = State::kNoStorage;
      return selection.status;
    }
    selected_storage_ = std::move(selection.storage);
  }
  state_ = State::kReady;
  return Status::kSuccess;
}

StorageSelection XamProfileCompat::SelectApplicationPrivateStorage() const {
  auto candidate = std::find_if(
      config_.storage.cbegin(), config_.storage.cend(), [this](const StorageCandidate& storage) {
        return storage.device_id == kPrivateStorageDeviceId && storage.writable &&
               storage.report_to_guest &&
               storage.storage_class == StorageClass::kApplicationPrivate &&
               !storage.root.empty();
      });
  if (candidate == config_.storage.cend()) {
    return {.status = Status::kDeviceNotConnected, .storage = {}};
  }
  return {.status = Status::kSuccess,
          .storage = {.device_id = candidate->device_id,
                      .device_type = 1,
                      .storage_class = candidate->storage_class,
                      .root = candidate->root,
                      .writable = candidate->writable}};
}

StorageSelection XamProfileCompat::SelectStorage(std::uint32_t requested_device_id) const {
  if (!signed_in_) {
    return {.status = Status::kNotLoggedOn, .storage = {}};
  }
  if (requested_device_id == 0 || requested_device_id == kPrivateStorageDeviceId) {
    return SelectApplicationPrivateStorage();
  }
  return {.status = Status::kDeviceNotConnected, .storage = {}};
}

std::vector<StorageInfo> XamProfileCompat::EnumerateStorage() const {
  std::vector<StorageInfo> result;
  if (!signed_in_) {
    return result;
  }
  for (const StorageCandidate& candidate : config_.storage) {
    if (!candidate.report_to_guest || candidate.root.empty()) {
      continue;
    }
    if (candidate.storage_class == StorageClass::kRemovable &&
        (!config_.allow_removable_storage_write || !candidate.writable)) {
      continue;
    }
    result.push_back({.device_id = candidate.device_id,
                      .device_type = candidate.storage_class == StorageClass::kApplicationPrivate
                                         ? 1u
                                         : 4u,
                      .storage_class = candidate.storage_class,
                      .root = candidate.root,
                      .writable = candidate.writable});
  }
  return result;
}

std::filesystem::path XamProfileCompat::ProfileSettingsRoot() const {
  if (!selected_storage_) {
    return {};
  }
  return selected_storage_->root / std::format("{:08X}", config_.title_id) / "profile";
}

std::filesystem::path XamProfileCompat::ProfileSettingsDirectory() const {
  const std::filesystem::path root = ProfileSettingsRoot();
  return root.empty() ? root : root / config_.user.name;
}

bool XamProfileCompat::IsSafePathComponent(std::string_view value) const {
  if (value.empty() || value == "." || value == "..") {
    return false;
  }
  return std::none_of(value.cbegin(), value.cend(), [](char character) {
    return character == '/' || character == '\\' || character == '\0';
  });
}

SavePathResult XamProfileCompat::ResolveSavePath(const SaveRequest& request) const {
  if (!IsReadyForSaves()) {
    return {.status = Status::kNotLoggedOn, .package_path = {}, .header_path = {}};
  }
  if (request.content_type != kSavedGameContentType ||
      request.title_id != config_.title_id ||
      !IsSafePathComponent(request.file_name)) {
    return {.status = Status::kInvalidArgument, .package_path = {}, .header_path = {}};
  }
  if (request.device_id != 0 && request.device_id != kPrivateStorageDeviceId) {
    return {.status = Status::kDeviceNotConnected, .package_path = {}, .header_path = {}};
  }
  if (!config_.allow_foreign_content && !IsValidNotSetOwner(request.owner_xuid) &&
      request.owner_xuid != config_.user.xuid) {
    return {.status = Status::kAccessDenied, .package_path = {}, .header_path = {}};
  }

  const std::filesystem::path root = selected_storage_->root;
  const std::uint64_t owner_xuid =
      IsValidNotSetOwner(request.owner_xuid) ? config_.user.xuid : request.owner_xuid;
  const std::filesystem::path owner =
      root / std::format("{:016X}", owner_xuid) / std::format("{:08X}", request.title_id);
  const std::filesystem::path package =
      owner / std::format("{:08X}", request.content_type) / request.file_name;
  const std::filesystem::path header = owner / "Headers" /
                                       std::format("{:08X}", request.content_type) /
                                       (request.file_name + ".header");
  return {.status = Status::kSuccess, .package_path = package, .header_path = header};
}

ProfileReadResult XamProfileCompat::ReadProfileSettings(
    std::uint32_t user_index, const std::vector<std::uint32_t>& setting_ids,
    const std::optional<std::uint64_t>& by_xuid) const {
  if (!IsReadyForProfile()) {
    return {.status = Status::kNotLoggedOn, .settings = {}};
  }
  if (!by_xuid && !IsLocalUser(user_index)) {
    return {.status = Status::kNoSuchUser, .settings = {}};
  }

  const bool own_profile = !by_xuid || *by_xuid == config_.user.xuid;
  ProfileReadResult result;
  result.settings.reserve(setting_ids.size());
  for (const std::uint32_t setting_id : setting_ids) {
    ProfileSettingView view{.setting_id = setting_id};
    if (own_profile) {
      const auto found = settings_.find(setting_id);
      if (found != settings_.cend()) {
        view.source = IsTitleSpecificSetting(setting_id) ? kProfileSourceTitle : kProfileSourceUser;
        view.type = found->second.type;
        view.bytes = found->second.bytes;
      }
    }
    if (view.source == kProfileSourceNone) {
      view.type = ProfileSettingType::kUnset;
    }
    result.settings.push_back(std::move(view));
  }
  return result;
}

Status XamProfileCompat::WriteProfileSetting(std::uint32_t user_index, ProfileSetting setting) {
  if (!IsReadyForProfile()) {
    return Status::kNotLoggedOn;
  }
  if (!IsLocalUser(user_index)) {
    return Status::kNoSuchUser;
  }
  if (setting.type == ProfileSettingType::kUnset) {
    return Status::kSuccess;
  }
  settings_.insert_or_assign(setting.setting_id, std::move(setting));
  return Status::kSuccess;
}

std::string_view ToString(Status status) {
  switch (status) {
    case Status::kSuccess:
      return "success";
    case Status::kFileNotFound:
      return "file_not_found";
    case Status::kPathNotFound:
      return "path_not_found";
    case Status::kAccessDenied:
      return "access_denied";
    case Status::kInvalidArgument:
      return "invalid_argument";
    case Status::kInsufficientBuffer:
      return "insufficient_buffer";
    case Status::kNotLoggedOn:
      return "not_logged_on";
    case Status::kNoSuchUser:
      return "no_such_user";
    case Status::kDeviceNotConnected:
      return "device_not_connected";
  }
  return "unknown";
}

std::string_view ToString(SigninState state) {
  switch (state) {
    case SigninState::kNotSignedIn:
      return "not_signed_in";
    case SigninState::kSignedInLocally:
      return "signed_in_locally";
    case SigninState::kSignedInToLive:
      return "signed_in_to_live";
  }
  return "unknown";
}

std::string_view ToString(ProfileSettingType type) {
  switch (type) {
    case ProfileSettingType::kUnset:
      return "unset";
    case ProfileSettingType::kInt32:
      return "int32";
    case ProfileSettingType::kInt64:
      return "int64";
    case ProfileSettingType::kDouble:
      return "double";
    case ProfileSettingType::kUnicode:
      return "unicode";
    case ProfileSettingType::kFloat:
      return "float";
    case ProfileSettingType::kBinary:
      return "binary";
    case ProfileSettingType::kDateTime:
      return "datetime";
  }
  return "unknown";
}

}  // namespace ds::xam_profile_compat
