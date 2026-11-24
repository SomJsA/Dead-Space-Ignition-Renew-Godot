#pragma once

#include <cstdint>
#include <filesystem>
#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace ds::xam_profile_compat {

inline constexpr std::uint32_t kUserIndexAny = 0xFF;
inline constexpr std::uint32_t kLocalUserIndex = 0;
inline constexpr std::uint64_t kLocalUserXuid = UINT64_C(0xB13EBABEBABEBABE);
inline constexpr std::uint32_t kDeadSpaceIgnitionTitleId = 0x58410A7Bu;
inline constexpr std::uint32_t kPrivateStorageDeviceId = 1;
inline constexpr std::uint32_t kSavedGameContentType = 0x00000001u;

/** Xbox 360 XUSER_SIGNIN_STATE values. */
enum class SigninState : std::uint32_t {
  kNotSignedIn = 0,
  kSignedInLocally = 1,
  kSignedInToLive = 2,
};

/** X_RESULT/HRESULT values relevant to the profile and storage compatibility surface. */
enum class Status : std::uint32_t {
  kSuccess = 0x00000000u,
  kFileNotFound = 0x80070002u,
  kPathNotFound = 0x80070003u,
  kAccessDenied = 0x80070005u,
  kInvalidArgument = 0x80070057u,
  kInsufficientBuffer = 0x8007007Au,
  kNotLoggedOn = 0x800704DDu,
  kNoSuchUser = 0x80070525u,
  kDeviceNotConnected = 0x8007048Fu,
};

enum class StorageClass : std::uint8_t {
  kApplicationPrivate,
  kRemovable,
};

enum class ProfileSettingType : std::uint8_t {
  kUnset = 0xFF,
  kInt32 = 1,
  kInt64 = 2,
  kDouble = 3,
  kUnicode = 4,
  kFloat = 5,
  kBinary = 6,
  kDateTime = 7,
};

struct UserConfig {
  std::uint32_t user_index = kLocalUserIndex;
  std::uint64_t xuid = kLocalUserXuid;
  std::string name = "User";
  bool auto_sign_in_locally = true;
};

struct StorageCandidate {
  std::uint32_t device_id = kPrivateStorageDeviceId;
  StorageClass storage_class = StorageClass::kApplicationPrivate;
  std::filesystem::path root;
  bool writable = true;
  bool report_to_guest = true;
};

struct Config {
  std::uint32_t title_id = kDeadSpaceIgnitionTitleId;
  UserConfig user;
  std::vector<StorageCandidate> storage;
  bool enable_xbox_live = false;
  bool allow_removable_storage_write = false;
  bool allow_foreign_content = false;
};

struct SigninInfo {
  Status status = Status::kNoSuchUser;
  std::uint32_t user_index = 0;
  std::uint64_t xuid = 0;
  SigninState signin_state = SigninState::kNotSignedIn;
  std::string name;
};

struct StorageInfo {
  std::uint32_t device_id = 0;
  std::uint32_t device_type = 0;
  StorageClass storage_class = StorageClass::kApplicationPrivate;
  std::filesystem::path root;
  bool writable = false;
};

struct StorageSelection {
  Status status = Status::kDeviceNotConnected;
  StorageInfo storage;
};

struct ProfileSetting {
  std::uint32_t setting_id = 0;
  ProfileSettingType type = ProfileSettingType::kUnset;
  std::vector<std::uint8_t> bytes;
};

struct ProfileSettingView {
  std::uint32_t setting_id = 0;
  std::uint32_t source = 0;
  ProfileSettingType type = ProfileSettingType::kUnset;
  std::vector<std::uint8_t> bytes;
};

struct ProfileReadResult {
  Status status = Status::kSuccess;
  std::vector<ProfileSettingView> settings;
};

struct SaveRequest {
  std::uint32_t device_id = 0;
  std::uint32_t content_type = kSavedGameContentType;
  std::uint64_t owner_xuid = 0;
  std::uint32_t title_id = kDeadSpaceIgnitionTitleId;
  std::string file_name;
};

struct SavePathResult {
  Status status = Status::kAccessDenied;
  std::filesystem::path package_path;
  std::filesystem::path header_path;
};

/**
 * Host-owned compatibility state for one offline Xbox 360 user.
 *
 * The class models the decisions that the Android ReXGlue XAM layer needs:
 * local sign-in, profile ownership, private-storage selection and deterministic
 * path construction. It does not own scene/splash transitions or touch files.
 */
class XamProfileCompat {
 public:
  explicit XamProfileCompat(Config config);

  /** Validates the single-user policy and auto-signs the local user. */
  Status Start();
  void Stop();

  bool IsStarted() const { return state_ != State::kStopped && state_ != State::kInvalidConfig; }
  bool IsReadyForProfile() const;
  bool IsReadyForSaves() const;
  bool IsOnlineEnabled() const { return false; }
  bool IsLiveEnabled() const { return false; }
  std::uint32_t MembershipTier() const { return 0; }

  SigninState GetSigninState(std::uint32_t user_index,
                             std::uint32_t user_index_any = kUserIndexAny) const;
  SigninInfo GetSigninInfo(std::uint32_t user_index) const;
  Status GetXuid(std::uint32_t user_index, std::uint32_t type_mask,
                 std::uint64_t& xuid) const;

  /** Models XamShowSigninUI as an immediate no-Live local-user completion. */
  Status CompleteSigninUi();

  StorageSelection SelectStorage(std::uint32_t requested_device_id) const;
  std::vector<StorageInfo> EnumerateStorage() const;
  const std::optional<StorageInfo>& SelectedStorage() const { return selected_storage_; }

  std::filesystem::path ProfileSettingsRoot() const;
  std::filesystem::path ProfileSettingsDirectory() const;
  SavePathResult ResolveSavePath(const SaveRequest& request) const;

  ProfileReadResult ReadProfileSettings(std::uint32_t user_index,
                                        const std::vector<std::uint32_t>& setting_ids,
                                        const std::optional<std::uint64_t>& by_xuid) const;
  Status WriteProfileSetting(std::uint32_t user_index, ProfileSetting setting);

 private:
  enum class State {
    kStopped,
    kInvalidConfig,
    kReady,
    kNoStorage,
  };

  Status ValidateConfig() const;
  bool IsLocalUser(std::uint32_t user_index) const;
  bool IsSafePathComponent(std::string_view value) const;
  StorageSelection SelectApplicationPrivateStorage() const;

  Config config_;
  State state_ = State::kStopped;
  bool signed_in_ = false;
  std::optional<StorageInfo> selected_storage_;
  std::map<std::uint32_t, ProfileSetting> settings_;
};

std::string_view ToString(Status status);
std::string_view ToString(SigninState state);
std::string_view ToString(ProfileSettingType type);

}  // namespace ds::xam_profile_compat
