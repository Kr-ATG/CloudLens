// CloudLens Windows 右键菜单扩展（IExplorerCommand）。
//
// 两个独立菜单项：
//   · 上传到 CloudLens 云盘   → cloudlens-engine.exe --shell-upload "<path>"...
//   · 设置为自动同步           → cloudlens-engine.exe --shell-sync "<path>"
//
// MSIX 包通过 COM surrogate（dllhost.exe）加载；未打包版本通过 HKCU 动词调用同一个 exe。

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include <windows.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <shellapi.h>
#include <shlwapi.h>

#include <cwchar>
#include <string>

namespace {

// {A3B7C1D2-4E5F-4A6B-9C8D-0E1F2A3B4C5D}
const CLSID kClsidUpload = {
    0xA3B7C1D2, 0x4E5F, 0x4A6B, {0x9C, 0x8D, 0x0E, 0x1F, 0x2A, 0x3B, 0x4C, 0x5D}};
// {B4C8D2E3-5F60-4B7C-8D9E-1F2A3B4C5D6E}
const CLSID kClsidSync = {
    0xB4C8D2E3, 0x5F60, 0x4B7C, {0x8D, 0x9E, 0x1F, 0x2A, 0x3B, 0x4C, 0x5D, 0x6E}};

HINSTANCE g_instance = nullptr;
LONG g_object_count = 0;

std::wstring ModuleDir() {
  wchar_t path[MAX_PATH] = {};
  DWORD length = GetModuleFileNameW(g_instance, path, MAX_PATH);
  std::wstring full(path, length);
  const size_t slash = full.find_last_of(L"\\/");
  return slash == std::wstring::npos ? full : full.substr(0, slash);
}

std::wstring EnginePath() { return ModuleDir() + L"\\cloudlens-engine.exe"; }

std::wstring IconPath() {
  const std::wstring app = ModuleDir() + L"\\cloudlens.exe";
  if (GetFileAttributesW(app.c_str()) != INVALID_FILE_ATTRIBUTES) {
    return app + L",0";
  }
  return EnginePath() + L",0";
}

class ExplorerCommand final : public IExplorerCommand {
 public:
  explicit ExplorerCommand(bool sync) : sync_(sync) {
    InterlockedIncrement(&g_object_count);
  }

  // IUnknown
  IFACEMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
    if (ppv == nullptr) {
      return E_POINTER;
    }
    if (riid == IID_IUnknown || riid == IID_IExplorerCommand) {
      *ppv = static_cast<IExplorerCommand*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&ref_); }

  IFACEMETHODIMP_(ULONG) Release() override {
    const ULONG ref = InterlockedDecrement(&ref_);
    if (ref == 0) {
      InterlockedDecrement(&g_object_count);
      delete this;
    }
    return ref;
  }

  // IExplorerCommand
  IFACEMETHODIMP GetTitle(IShellItemArray*, PWSTR* name) override {
    return SHStrDupW(sync_ ? L"设置为自动同步" : L"上传到 CloudLens 云盘", name);
  }

  IFACEMETHODIMP GetIcon(IShellItemArray*, PWSTR* icon) override {
    const std::wstring value = IconPath();
    return SHStrDupW(value.c_str(), icon);
  }

  IFACEMETHODIMP GetToolTip(IShellItemArray*, PWSTR* tip) override {
    return SHStrDupW(sync_ ? L"把这个文件夹设为 CloudLens 自动同步目录"
                           : L"上传到 CloudLens 云盘（支持文件和整个文件夹）",
                     tip);
  }

  IFACEMETHODIMP GetCanonicalName(GUID* guid) override {
    if (guid == nullptr) {
      return E_POINTER;
    }
    *guid = sync_ ? kClsidSync : kClsidUpload;
    return S_OK;
  }

  IFACEMETHODIMP GetState(IShellItemArray*, BOOL, EXPCMDSTATE* state) override {
    if (state == nullptr) {
      return E_POINTER;
    }
    *state = ECS_ENABLED;
    return S_OK;
  }

  IFACEMETHODIMP Invoke(IShellItemArray* items, IBindCtx*) override {
    if (items == nullptr) {
      return E_INVALIDARG;
    }
    DWORD count = 0;
    if (FAILED(items->GetCount(&count)) || count == 0) {
      return S_OK;
    }
    std::wstring arguments = sync_ ? L"--shell-sync" : L"--shell-upload";
    for (DWORD index = 0; index < count; ++index) {
      IShellItem* item = nullptr;
      if (FAILED(items->GetItemAt(index, &item)) || item == nullptr) {
        continue;
      }
      PWSTR path = nullptr;
      if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path)) &&
          path != nullptr) {
        arguments += L" \"";
        arguments += path;
        arguments += L"\"";
        CoTaskMemFree(path);
      }
      item->Release();
      if (sync_) {
        break;  // 自动同步只取第一个路径（文件则取其所在文件夹）
      }
    }
    if (arguments.size() <= wcslen(sync_ ? L"--shell-sync" : L"--shell-upload")) {
      return S_OK;
    }
    Launch(arguments);
    return S_OK;
  }

  IFACEMETHODIMP GetFlags(EXPCMDFLAGS* flags) override {
    if (flags == nullptr) {
      return E_POINTER;
    }
    *flags = ECF_DEFAULT;
    return S_OK;
  }

  IFACEMETHODIMP EnumSubCommands(IEnumExplorerCommand** commands) override {
    if (commands != nullptr) {
      *commands = nullptr;
    }
    return E_NOTIMPL;
  }

 private:
  ~ExplorerCommand() = default;

  void Launch(const std::wstring& arguments) {
    const std::wstring engine = EnginePath();
    SHELLEXECUTEINFOW info = {};
    info.cbSize = sizeof(info);
    info.fMask = SEE_MASK_FLAG_NO_UI | SEE_MASK_NOASYNC;
    info.lpVerb = L"open";
    info.lpFile = engine.c_str();
    info.lpParameters = arguments.c_str();
    info.nShow = SW_HIDE;
    ShellExecuteExW(&info);
  }

  LONG ref_ = 1;
  bool sync_ = false;
};

class ClassFactory final : public IClassFactory {
 public:
  explicit ClassFactory(bool sync) : sync_(sync) {}

  IFACEMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
    if (ppv == nullptr) {
      return E_POINTER;
    }
    if (riid == IID_IUnknown || riid == IID_IClassFactory) {
      *ppv = static_cast<IClassFactory*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&ref_); }

  IFACEMETHODIMP_(ULONG) Release() override {
    const ULONG ref = InterlockedDecrement(&ref_);
    if (ref == 0) {
      delete this;
    }
    return ref;
  }

  IFACEMETHODIMP CreateInstance(IUnknown* outer, REFIID riid, void** ppv) override {
    if (ppv == nullptr) {
      return E_POINTER;
    }
    *ppv = nullptr;
    if (outer != nullptr) {
      return CLASS_E_NOAGGREGATION;
    }
    auto* command = new (std::nothrow) ExplorerCommand(sync_);
    if (command == nullptr) {
      return E_OUTOFMEMORY;
    }
    const HRESULT hr = command->QueryInterface(riid, ppv);
    command->Release();
    return hr;
  }

  IFACEMETHODIMP LockServer(BOOL) override { return S_OK; }

 private:
  ~ClassFactory() = default;

  LONG ref_ = 1;
  bool sync_ = false;
};

}  // namespace

extern "C" HRESULT __stdcall DllGetClassObject(REFCLSID clsid, REFIID riid,
                                                void** ppv) {
  if (ppv == nullptr) {
    return E_POINTER;
  }
  bool sync = false;
  if (IsEqualCLSID(clsid, kClsidUpload)) {
    sync = false;
  } else if (IsEqualCLSID(clsid, kClsidSync)) {
    sync = true;
  } else {
    return CLASS_E_CLASSNOTAVAILABLE;
  }
  auto* factory = new (std::nothrow) ClassFactory(sync);
  if (factory == nullptr) {
    return E_OUTOFMEMORY;
  }
  const HRESULT hr = factory->QueryInterface(riid, ppv);
  factory->Release();
  return hr;
}

extern "C" HRESULT __stdcall DllCanUnloadNow() {
  return g_object_count == 0 ? S_OK : S_FALSE;
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
  if (reason == DLL_PROCESS_ATTACH) {
    g_instance = instance;
    DisableThreadLibraryCalls(instance);
  }
  return TRUE;
}
