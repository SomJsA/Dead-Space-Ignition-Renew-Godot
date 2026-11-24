#include <cstdio>
#include <cstdlib>
#include <vector>

#include <vulkan/vulkan.h>

namespace {

bool Check(VkResult result, const char* operation) {
  if (result == VK_SUCCESS) {
    return true;
  }
  std::fprintf(stderr, "%s failed: %d\n", operation, static_cast<int>(result));
  return false;
}

}  // namespace

int main() {
  VkApplicationInfo application_info{};
  application_info.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
  application_info.pApplicationName = "HLEIG-Vulkan-Extension-Probe";
  application_info.applicationVersion = 1;
  application_info.pEngineName = "HLEIG";
  application_info.engineVersion = 1;
  application_info.apiVersion = VK_API_VERSION_1_0;

  VkInstanceCreateInfo instance_create_info{};
  instance_create_info.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
  instance_create_info.pApplicationInfo = &application_info;

  VkInstance instance = VK_NULL_HANDLE;
  if (!Check(vkCreateInstance(&instance_create_info, nullptr, &instance),
             "vkCreateInstance")) {
    return EXIT_FAILURE;
  }

  uint32_t physical_device_count = 0;
  if (!Check(vkEnumeratePhysicalDevices(instance, &physical_device_count, nullptr),
             "vkEnumeratePhysicalDevices(count)") ||
      physical_device_count == 0) {
    vkDestroyInstance(instance, nullptr);
    return EXIT_FAILURE;
  }

  std::vector<VkPhysicalDevice> physical_devices(physical_device_count);
  if (!Check(vkEnumeratePhysicalDevices(instance, &physical_device_count,
                                        physical_devices.data()),
             "vkEnumeratePhysicalDevices")) {
    vkDestroyInstance(instance, nullptr);
    return EXIT_FAILURE;
  }

  for (uint32_t device_index = 0; device_index < physical_device_count; ++device_index) {
    VkPhysicalDeviceProperties properties{};
    vkGetPhysicalDeviceProperties(physical_devices[device_index], &properties);
    std::printf("device[%u]=%s api=%u.%u.%u\n", device_index, properties.deviceName,
                VK_API_VERSION_MAJOR(properties.apiVersion),
                VK_API_VERSION_MINOR(properties.apiVersion),
                VK_API_VERSION_PATCH(properties.apiVersion));

    uint32_t extension_count = 0;
    if (!Check(vkEnumerateDeviceExtensionProperties(physical_devices[device_index], nullptr,
                                                    &extension_count, nullptr),
               "vkEnumerateDeviceExtensionProperties(count)")) {
      continue;
    }
    std::vector<VkExtensionProperties> extensions(extension_count);
    if (!Check(vkEnumerateDeviceExtensionProperties(physical_devices[device_index], nullptr,
                                                    &extension_count, extensions.data()),
               "vkEnumerateDeviceExtensionProperties")) {
      continue;
    }
    for (const VkExtensionProperties& extension : extensions) {
      std::printf("extension=%s version=%u\n", extension.extensionName,
                  extension.specVersion);
    }
  }

  vkDestroyInstance(instance, nullptr);
  return EXIT_SUCCESS;
}
