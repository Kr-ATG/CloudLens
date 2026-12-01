// CloudLens Windows 11 新版右键菜单扩展（IExplorerCommand）。
//
// Explorer 原生菜单的条目由系统绘制，无法换肤；所以这里只注册一个
// 「CloudLens 云镜」入口，点击后由引擎弹出我们自绘的操作面板
// （上传 / 打开编辑 / 立即同步 / 打开主界面）。
//
// 由 MSIX 包以 COM surrogate（dllhost.exe）方式加载。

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
const CLSID kClsidMenu = {
    0xA3B7C1D2, 0x4E5F, 0x4A6B, {0x9C, 0x8D, 0x0E, 0x1F, 0x2A, 0x3B, 0x4C, 0x5D}};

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
  ExplorerCommand() { InterlockedIncrement(&g_object_count); }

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
    return SHStrDupW(L"CloudLens 云镜", name);
  }

  IFACEMETHODIMP GetIcon(IShellItemArray*, PWSTR* icon) override {
    const std::wstring value = IconPath();
    return SHStrDupW(value.c_str(), icon);
  }

  IFACEMETHODIMP GetToolTip(IShellItemArray*, PWSTR* tip) override {
    return SHStrDupW(L"上传到云盘、打开编辑或立即同步", tip);
  }

  IFACEMETHODIMP GetCanonicalName(GUID* guid) override {
    if (guid == nullptr) {
      return E_POINTER;
    }
    *guid = kClsidMenu;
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
    if (FAILED(items->GetCount(&count))) {
      return S_OK;
    }
    std::wstring arguments = L"--shell-menu";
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
    }
    if (arguments.size() <= wcslen(L"--shell-menu")) {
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
};

class ClassFactory final : public IClassFactory {
 public:
  ClassFactory() = default;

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
    auto* command = new (std::nothrow) ExplorerCommand();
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
};

}  // namespace

extern "C" HRESULT __stdcall DllGetClassObject(REFCLSID clsid, REFIID riid,
                                                void** ppv) {
  if (ppv == nullptr) {
    return E_POINTER;
  }
  if (!IsEqualCLSID(clsid, kClsidMenu)) {
    return CLASS_E_CLASSNOTAVAILABLE;
  }
  auto* factory = new (std::nothrow) ClassFactory();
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
