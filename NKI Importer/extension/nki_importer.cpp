// NKI Importer - REAPER extension (macOS and Windows).
// Subclasses the arrange view and catches WM_DROPFILES before REAPER sees it:
//   * only Kontakt files (.nki instruments, .nkm multis, or folders holding some) dropped ->
//     swallowed, so no "Could not import..." popup
//   * mixed with other files -> Kontakt files removed from the drop, the rest imports as usual
// The Kontakt file/folder paths go to ExtState "Saxmand_NKI_Importer" / "dropQueue" (newline separated),
// and the import script is started unless it is already running (ExtState "busy"); the
// Lua side does the actual Kontakt work.

#include <cctype>
#include <cstring>
#include <string>
#include <vector>

#ifdef _WIN32
#include <windows.h>
#include <shellapi.h>
#include <shlobj.h> // DROPFILES
#else
#include <objc/message.h>
#include <objc/runtime.h>
#endif

#include "sdk/reaper_plugin.h"

static const char *SECTION = "Saxmand_NKI_Importer";
static const char *QUEUE_KEY = "dropQueue";
static const char *VERSION = "1.0"; // adds the NKI_DropFile API
static const char *SCRIPT_NAME = "Saxmand_NKI Importer - Import dropped files.lua";
#ifdef _WIN32
static const char PATH_SEP = '\\';
#else
static const char PATH_SEP = '/';
#endif

// REAPER API
static void (*ShowConsoleMsg)(const char *msg);
static const char *(*GetExtState)(const char *section, const char *key);
static void (*SetExtState)(const char *section, const char *key, const char *value, bool persist);
static int (*plugin_register)(const char *name, void *infostruct);
static const char *(*GetResourcePath)();
static int (*AddRemoveReaScript)(bool add, int sectionID, const char *scriptfn, bool commit);
static void (*Main_OnCommand)(int command, int flag);
static const char *(*EnumerateFiles)(const char *path, int fileindex);
static const char *(*EnumerateSubdirectories)(const char *path, int subdirindex);

static HWND g_mainHwnd;
static HWND g_arrange;
static WNDPROC g_prevArrangeProc;
// Diagnosis: published into ExtState so a script can see what the hook actually did, instead
// of a dead drop looking the same whatever went wrong.
static int g_dropsArrange, g_dropsTcp, g_dropsParent, g_dropsParentMine;
static HWND g_dropParent;
static WNDPROC g_prevParentProc;
static bool g_tcpProcInstalled, g_arrangeProcInstalled;
static const char *g_acceptHow = "not tried";
static bool g_runPending;

// ---------------------------------------------------------------- platform layer
// initPlatform, setWndProc, callPrevProc, dropFiles, rewriteDrop, DragFinish

#ifdef _WIN32

static bool initPlatform() { return true; }

static WNDPROC setWndProc(HWND hwnd, WNDPROC proc)
{
  return (WNDPROC)SetWindowLongPtrW(hwnd, GWLP_WNDPROC, (LONG_PTR)proc);
}

static LRESULT callPrevProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam)
{
  return CallWindowProcW(g_prevArrangeProc, hwnd, msg, wParam, lParam);
}

static std::string toUtf8(const wchar_t *w)
{
  int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  std::string s(n > 1 ? n - 1 : 0, '\0');
  if (n > 1) WideCharToMultiByte(CP_UTF8, 0, w, -1, &s[0], n, nullptr, nullptr);
  return s;
}

static std::wstring toWide(const std::string &s)
{
  int n = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, nullptr, 0);
  std::wstring w(n > 1 ? n - 1 : 0, L'\0');
  if (n > 1) MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, &w[0], n);
  return w;
}

// File list of a drop, as UTF-8.
static std::vector<std::string> dropFiles(HDROP drop)
{
  std::vector<std::string> files;
  UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; i++) {
    UINT len = DragQueryFileW(drop, i, nullptr, 0);
    std::wstring buf(len + 1, L'\0');
    if (!DragQueryFileW(drop, i, &buf[0], len + 1)) continue;
    buf.resize(len);
    files.push_back(toUtf8(buf.c_str()));
  }
  return files;
}

// Rewrites the drop's file list in place to only contain `keep` (always shorter than the
// original, so it fits in the same allocation). Windows file lists are UTF-16 (fWide),
// double-null ended. Checks the list really starts with `first`.
static bool rewriteDrop(HDROP drop, const std::string &first, const std::vector<std::string> &keep)
{
  DROPFILES *df = (DROPFILES *)GlobalLock(drop);
  if (!df) return false;
  bool ok = false;
  wchar_t *p = (wchar_t *)((char *)df + df->pFiles);
  if (df->fWide && toUtf8(p) == first) {
    for (const std::string &fn : keep) {
      std::wstring w = toWide(fn);
      memcpy(p, w.c_str(), (w.size() + 1) * sizeof(wchar_t));
      p += w.size() + 1;
    }
    *p = 0;
    ok = true;
  }
  GlobalUnlock(drop);
  return ok;
}

#else // macOS: SWELL

static LONG_PTR (*SWELL_SetWindowLong)(HWND hwnd, int idx, LONG_PTR val);
static HWND (*GetDlgItem)(HWND hwnd, int id);
static UINT (*SWELL_DragQueryFile)(HDROP drop, UINT index, char *buf, UINT bufsz);
static void (*DragFinish)(HDROP drop);
static void *(*GlobalLock)(HANDLE h);

static HWND (*SWELL_GetWindow)(HWND hwnd, int rel);
static void (*SWELL_GetWindowRect)(HWND hwnd, RECT *r);
static int (*SWELL_IsWindowVisible)(HWND hwnd);
static void (*SWELL_DragAcceptFiles)(HWND hwnd, BOOL accept);
static void (*SWELL_ClientToScreen)(HWND hwnd, POINT *p);
static UINT (*SWELL_DragQueryPoint)(HDROP drop, POINT *p);
static int (*SWELL_GetClassName)(HWND hwnd, char *buf, int bufsz);

// REAPER provides SWELL through its app delegate (same as WDL's swell-modstub.mm).
static bool initPlatform()
{
  typedef id (*MsgSendClass)(Class, SEL);
  typedef id (*MsgSendId)(id, SEL);
  id app = ((MsgSendClass)objc_msgSend)(objc_getClass("NSApplication"), sel_registerName("sharedApplication"));
  id del = app ? ((MsgSendId)objc_msgSend)(app, sel_registerName("delegate")) : nullptr;
  SEL sel = sel_registerName("swellGetAPPAPIFunc");
  if (!del || !class_respondsToSelector(object_getClass(del), sel)) return false;

  void *(*get)(const char *) = (void *(*)(const char *))((MsgSendId)objc_msgSend)(del, sel);
  if (!get || get(nullptr) != (void *)0x100) return false;

  *(void **)&SWELL_SetWindowLong = get("SetWindowLong");
  *(void **)&GetDlgItem = get("GetDlgItem");
  *(void **)&SWELL_DragQueryFile = get("DragQueryFile");
  *(void **)&DragFinish = get("DragFinish");
  *(void **)&GlobalLock = get("GlobalLock");
  // for the TCP drop hook; the extension works without them
  *(void **)&SWELL_GetWindow = get("GetWindow");
  *(void **)&SWELL_GetWindowRect = get("GetWindowRect");
  *(void **)&SWELL_IsWindowVisible = get("IsWindowVisible");
  *(void **)&SWELL_DragAcceptFiles = get("DragAcceptFiles");
  *(void **)&SWELL_ClientToScreen = get("ClientToScreen");
  *(void **)&SWELL_DragQueryPoint = get("DragQueryPoint");
  *(void **)&SWELL_GetClassName = get("GetClassName");
  return SWELL_SetWindowLong && GetDlgItem && SWELL_DragQueryFile && DragFinish;
}

static WNDPROC setWndProc(HWND hwnd, WNDPROC proc)
{
  return (WNDPROC)SWELL_SetWindowLong(hwnd, GWL_WNDPROC, (LONG_PTR)proc);
}

static LRESULT callPrevProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam)
{
  return g_prevArrangeProc(hwnd, msg, wParam, lParam); // SWELL's CallWindowProc is just this macro
}

// File list of a drop (SWELL lists are UTF-8 already).
static std::vector<std::string> dropFiles(HDROP drop)
{
  std::vector<std::string> files;
  UINT count = SWELL_DragQueryFile(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; i++) {
    char buf[4096];
    if (SWELL_DragQueryFile(drop, i, buf, sizeof(buf))) files.push_back(buf);
  }
  return files;
}

// Rewrites the drop's file list in place to only contain `keep` (always shorter than the
// original, so it fits in the same allocation). SWELL file lists are UTF-8, double-null ended.
// Only relies on pFiles (offset 0), and checks the list really starts with `first`.
static bool rewriteDrop(HDROP drop, const std::string &first, const std::vector<std::string> &keep)
{
  DROPFILES *df = GlobalLock ? (DROPFILES *)GlobalLock(drop) : nullptr;
  if (!df) return false;
  char *p = (char *)df + df->pFiles;
  if (first != p) return false;
  for (const std::string &fn : keep) {
    memcpy(p, fn.c_str(), fn.size() + 1);
    p += fn.size() + 1;
  }
  *p = 0;
  return true;
}

#endif

// ---------------------------------------------------------------- synthetic drop
// NKI_DropFile(track, fx, path): loads a file into a plugin by handing its floating
// window a drag-and-drop, the way Finder/Explorer would - but synthesized entirely
// in-process: no cursor, no clicks, no Accessibility, and the window can be hidden or
// off-screen. Kontakt loads a dropped .nki/.nkm directly, so this skips its Files menu
// and the Load dialog. Registered as a ReaScript API; the Lua side falls back to the
// click automation when this returns false.

static HWND (*TrackFX_GetFloatingWindow)(MediaTrack *track, int index);

#ifdef _WIN32

// The IDataObject of the drop: one file as CF_HDROP, which is all Kontakt asks for.
// IIDs spelled out so no uuid import is needed.
static const IID NKI_IID_IUnknown = { 0x00000000, 0x0000, 0x0000, { 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };
static const IID NKI_IID_IDataObject = { 0x0000010e, 0x0000, 0x0000, { 0xC0, 0, 0, 0, 0, 0, 0, 0x46 } };

class NKIDataObject : public IDataObject
{
  LONG m_ref = 1;
  std::wstring m_path;

public:
  NKIDataObject(const std::wstring &path) : m_path(path) {}
  virtual ~NKIDataObject() {}

  STDMETHODIMP QueryInterface(REFIID riid, void **ppv)
  {
    if (!ppv) return E_POINTER;
    if (IsEqualIID(riid, NKI_IID_IUnknown) || IsEqualIID(riid, NKI_IID_IDataObject)) {
      *ppv = this;
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }
  STDMETHODIMP_(ULONG) AddRef() { return InterlockedIncrement(&m_ref); }
  STDMETHODIMP_(ULONG) Release()
  {
    ULONG r = InterlockedDecrement(&m_ref);
    if (!r) delete this;
    return r;
  }

  STDMETHODIMP GetData(FORMATETC *fmt, STGMEDIUM *med)
  {
    if (!fmt || !med) return E_INVALIDARG;
    if (fmt->cfFormat != CF_HDROP || !(fmt->tymed & TYMED_HGLOBAL)) return DV_E_FORMATETC;
    SIZE_T bytes = sizeof(DROPFILES) + (m_path.size() + 2) * sizeof(wchar_t);
    HGLOBAL h = GlobalAlloc(GHND, bytes);
    if (!h) return E_OUTOFMEMORY;
    DROPFILES *df = (DROPFILES *)::GlobalLock(h);
    df->pFiles = sizeof(DROPFILES);
    df->fWide = TRUE;
    wchar_t *p = (wchar_t *)(df + 1);
    memcpy(p, m_path.c_str(), (m_path.size() + 1) * sizeof(wchar_t));
    p[m_path.size() + 1] = 0; // double-null end
    GlobalUnlock(h);
    med->tymed = TYMED_HGLOBAL;
    med->hGlobal = h;
    med->pUnkForRelease = nullptr;
    return S_OK;
  }
  STDMETHODIMP QueryGetData(FORMATETC *fmt)
  {
    return (fmt && fmt->cfFormat == CF_HDROP && (fmt->tymed & TYMED_HGLOBAL)) ? S_OK : DV_E_FORMATETC;
  }
  STDMETHODIMP EnumFormatEtc(DWORD dir, IEnumFORMATETC **ppenum)
  {
    if (dir != DATADIR_GET || !ppenum) return E_NOTIMPL;
    FORMATETC fmt = { CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL };
    return SHCreateStdEnumFmtEtc(1, &fmt, ppenum);
  }
  STDMETHODIMP GetDataHere(FORMATETC *, STGMEDIUM *) { return E_NOTIMPL; }
  STDMETHODIMP GetCanonicalFormatEtc(FORMATETC *, FORMATETC *out)
  {
    if (out) out->ptd = nullptr;
    return E_NOTIMPL;
  }
  STDMETHODIMP SetData(FORMATETC *, STGMEDIUM *, BOOL) { return E_NOTIMPL; }
  STDMETHODIMP DAdvise(FORMATETC *, DWORD, IAdviseSink *, DWORD *) { return OLE_E_ADVISENOTSUPPORTED; }
  STDMETHODIMP DUnadvise(DWORD) { return OLE_E_ADVISENOTSUPPORTED; }
  STDMETHODIMP EnumDAdvise(IEnumSTATDATA **) { return OLE_E_ADVISENOTSUPPORTED; }
};

// A window's OLE drop target, where RegisterDragDrop left it. Same process, so the
// property holds the interface pointer itself.
static IDropTarget *dropTargetOf(HWND hwnd)
{
  return hwnd ? (IDropTarget *)GetPropW(hwnd, L"OleDropTargetInterface") : nullptr;
}

struct FindDrop
{
  IDropTarget *target;
  HWND hwnd;
};

static BOOL CALLBACK findDropChild(HWND hwnd, LPARAM lp)
{
  FindDrop *fd = (FindDrop *)lp;
  IDropTarget *dt = dropTargetOf(hwnd);
  if (dt) {
    fd->target = dt;
    fd->hwnd = hwnd;
    return FALSE;
  }
  return TRUE;
}

static bool dropFileOnWindow(HWND hwnd, const char *path)
{
  FindDrop fd = { dropTargetOf(hwnd), hwnd };
  if (!fd.target) EnumChildWindows(hwnd, findDropChild, (LPARAM)&fd);
  if (!fd.target) return false;

  RECT r;
  GetWindowRect(fd.hwnd, &r);
  POINTL pt = { (r.left + r.right) / 2, (r.top + r.bottom) / 2 };

  NKIDataObject *data = new NKIDataObject(toWide(path));
  bool ok = false;
  DWORD effect = DROPEFFECT_COPY | DROPEFFECT_LINK | DROPEFFECT_MOVE;
  if (SUCCEEDED(fd.target->DragEnter(data, MK_LBUTTON, pt, &effect))) {
    effect = DROPEFFECT_COPY | DROPEFFECT_LINK | DROPEFFECT_MOVE;
    if (SUCCEEDED(fd.target->DragOver(MK_LBUTTON, pt, &effect)) && effect != DROPEFFECT_NONE) {
      effect = DROPEFFECT_COPY;
      ok = SUCCEEDED(fd.target->Drop(data, 0, pt, &effect)) && effect != DROPEFFECT_NONE;
    } else {
      fd.target->DragLeave();
    }
  }
  data->Release();
  return ok;
}

#else // macOS

// All Cocoa work goes through the ObjC runtime, like initPlatform above. No headers:
// the two structs below stand in for NSPoint/NSRect (doubles on both architectures).
struct NKIPoint { double x, y; };
struct NKIRect { NKIPoint origin, size; };

static id msg(id obj, const char *sel) { return ((id (*)(id, SEL))objc_msgSend)(obj, sel_registerName(sel)); }
static id msg1(id obj, const char *sel, id a) { return ((id (*)(id, SEL, id))objc_msgSend)(obj, sel_registerName(sel), a); }
static id cls(const char *name) { return (id)objc_getClass(name); }

static bool respondsTo(id obj, const char *sel)
{
  return obj && class_respondsToSelector(object_getClass(obj), sel_registerName(sel));
}

// What Kontakt's drag handling asks the NSDraggingInfo for: the pasteboard, the
// operation mask, the drop point, the (nil = external) source. One drop at a time,
// so plain globals carry the answers.
static id g_dragPasteboard;
static NKIPoint g_dragLocation;
static id g_dragWindow;

static id dragPasteboardIMP(id, SEL) { return g_dragPasteboard; }
static unsigned long dragMaskIMP(id, SEL) { return 1 | 2 | 4; } // copy | link | generic
static NKIPoint dragLocationIMP(id, SEL) { return g_dragLocation; }
static id dragWindowIMP(id, SEL) { return g_dragWindow; }
static id dragSourceIMP(id, SEL) { return nullptr; }
static long dragSeqIMP(id, SEL) { return 1; }

static id makeDraggingInfo()
{
  static Class klass;
  if (!klass) {
    klass = objc_allocateClassPair(objc_getClass("NSObject"), "SaxmandNKIDraggingInfo", 0);
    class_addMethod(klass, sel_registerName("draggingPasteboard"), (IMP)dragPasteboardIMP, "@@:");
    class_addMethod(klass, sel_registerName("draggingSourceOperationMask"), (IMP)dragMaskIMP, "L@:");
    class_addMethod(klass, sel_registerName("draggingLocation"), (IMP)dragLocationIMP, "{CGPoint=dd}@:");
    class_addMethod(klass, sel_registerName("draggingDestinationWindow"), (IMP)dragWindowIMP, "@@:");
    class_addMethod(klass, sel_registerName("draggingSource"), (IMP)dragSourceIMP, "@@:");
    class_addMethod(klass, sel_registerName("draggingSequenceNumber"), (IMP)dragSeqIMP, "q@:");
    objc_registerClassPair(klass);
  }
  return msg(msg(msg((id)klass, "alloc"), "init"), "autorelease");
}

// The deepest view that has registered for drags: the plugin's own view, not the
// containers REAPER wraps it in.
static id findDropView(id view)
{
  if (!view) return nullptr;
  id subviews = msg(view, "subviews");
  unsigned long n = subviews ? ((unsigned long (*)(id, SEL))objc_msgSend)(subviews, sel_registerName("count")) : 0;
  for (unsigned long i = 0; i < n; i++) {
    id sub = ((id (*)(id, SEL, unsigned long))objc_msgSend)(subviews, sel_registerName("objectAtIndex:"), i);
    id found = findDropView(sub);
    if (found) return found;
  }
  id types = msg(view, "registeredDraggedTypes");
  unsigned long t = types ? ((unsigned long (*)(id, SEL))objc_msgSend)(types, sel_registerName("count")) : 0;
  return t > 0 ? view : nullptr;
}

static bool dropFileOnWindow(HWND hwnd, const char *path)
{
  // SWELL hands out NSView or NSWindow pointers; accept either.
  id obj = (id)hwnd;
  id window = nullptr, root = nullptr;
  if (respondsTo(obj, "contentView")) {
    window = obj;
    root = msg(obj, "contentView");
  } else if (respondsTo(obj, "window")) {
    window = msg(obj, "window");
    root = window ? msg(window, "contentView") : obj;
  }
  if (!root) return false;

  id target = findDropView(root);
  if (!target) return false;

  // The file on a private pasteboard, in both flavors drop code reads.
  id nspath = ((id (*)(id, SEL, const char *))objc_msgSend)(cls("NSString"), sel_registerName("stringWithUTF8String:"), path);
  if (!nspath) return false;
  id url = msg1(cls("NSURL"), "fileURLWithPath:", nspath);
  id pb = msg(cls("NSPasteboard"), "pasteboardWithUniqueName");
  msg(pb, "clearContents");
  ((bool (*)(id, SEL, id))objc_msgSend)(pb, sel_registerName("writeObjects:"), msg1(cls("NSArray"), "arrayWithObject:", url));
  id filenamesType = ((id (*)(id, SEL, const char *))objc_msgSend)(cls("NSString"), sel_registerName("stringWithUTF8String:"), "NSFilenamesPboardType");
  ((long (*)(id, SEL, id, id))objc_msgSend)(pb, sel_registerName("addTypes:owner:"), msg1(cls("NSArray"), "arrayWithObject:", filenamesType), nullptr);
  ((bool (*)(id, SEL, id, id))objc_msgSend)(pb, sel_registerName("setPropertyList:forType:"), msg1(cls("NSArray"), "arrayWithObject:", nspath), filenamesType);

  // Drop point: the middle of the target view (Kontakt's rack area), in window coordinates.
#if defined(__x86_64__)
  NKIRect bounds = ((NKIRect (*)(id, SEL))objc_msgSend_stret)(target, sel_registerName("bounds"));
#else
  NKIRect bounds = ((NKIRect (*)(id, SEL))objc_msgSend)(target, sel_registerName("bounds"));
#endif
  NKIPoint center = { bounds.origin.x + bounds.size.x / 2, bounds.origin.y + bounds.size.y / 2 };
  g_dragLocation = ((NKIPoint (*)(id, SEL, NKIPoint, id))objc_msgSend)(target, sel_registerName("convertPoint:toView:"), center, nullptr);
  g_dragPasteboard = pb;
  g_dragWindow = window;

  // The destination protocol, in the order a real drag calls it. The operations from
  // entered and updated are OR'd: a view may answer only one of the two, and the
  // caller treats the plugin state - not this return value - as the real verdict.
  id info = makeDraggingInfo();
  unsigned long op = ((unsigned long (*)(id, SEL, id))objc_msgSend)(target, sel_registerName("draggingEntered:"), info);
  if (respondsTo(target, "draggingUpdated:"))
    op |= ((unsigned long (*)(id, SEL, id))objc_msgSend)(target, sel_registerName("draggingUpdated:"), info);
  bool performed = false;
  if (op) {
    bool prepared = true;
    if (respondsTo(target, "prepareForDragOperation:"))
      prepared = ((bool (*)(id, SEL, id))objc_msgSend)(target, sel_registerName("prepareForDragOperation:"), info);
    if (prepared && respondsTo(target, "performDragOperation:"))
      performed = ((bool (*)(id, SEL, id))objc_msgSend)(target, sel_registerName("performDragOperation:"), info);
    if (respondsTo(target, "concludeDragOperation:"))
      ((void (*)(id, SEL, id))objc_msgSend)(target, sel_registerName("concludeDragOperation:"), info);
  }
  if (respondsTo(target, "draggingEnded:"))
    ((void (*)(id, SEL, id))objc_msgSend)(target, sel_registerName("draggingEnded:"), info);
  g_dragPasteboard = nullptr;
  g_dragWindow = nullptr;
  return performed;
}

#endif

static bool NKI_DropFile(MediaTrack *track, int fx, const char *path)
{
  if (!track || !path || !*path || !TrackFX_GetFloatingWindow) return false;
  HWND hwnd = TrackFX_GetFloatingWindow(track, fx);
  if (!hwnd) return false;
  return dropFileOnWindow(hwnd, path);
}

static void *NKI_DropFile_vararg(void **arglist, int numparms)
{
  if (numparms < 3) return nullptr;
  bool ok = NKI_DropFile((MediaTrack *)arglist[0], (int)(intptr_t)arglist[1], (const char *)arglist[2]);
  return (void *)(intptr_t)(ok ? 1 : 0);
}

static const char *NKI_DropFile_def =
  "bool\0MediaTrack*,int,const char*\0track,fx,path\0"
  "Hands the file to the plugin as a synthesized drag-and-drop onto its floating window "
  "(TrackFX_Show mode 3 first; the window may be hidden or off-screen - no cursor is used). "
  "Kontakt loads a dropped .nki/.nkm directly, with no menu or dialog. Returns true when "
  "the plugin accepted the drop; whether it finished loading is yours to poll (vst_chunk).";

// ---------------------------------------------------------------- window walking
// Small platform shims for finding the TCP, below.

#ifdef _WIN32
static HWND nkiGetWindow(HWND h, int rel) { return GetWindow(h, rel); }
static bool nkiGetRect(HWND h, RECT *r) { return GetWindowRect(h, r) != 0; }
static bool nkiVisible(HWND h) { return IsWindowVisible(h) != 0; }
static void nkiAcceptFiles(HWND h) { DragAcceptFiles(h, TRUE); g_acceptHow = "win32"; }
static bool nkiDragPoint(HDROP d, POINT *p) { DragQueryPoint(d, p); return true; }
static void nkiClientToScreen(HWND h, POINT *p) { ClientToScreen(h, p); }
static bool nkiIsTcpClass(HWND h)
{
  char buf[64];
  buf[0] = 0;
  GetClassName(h, buf, sizeof(buf));
  return strcmp(buf, "REAPERTCPDisplay") == 0;
}
#else
static HWND nkiGetWindow(HWND h, int rel) { return SWELL_GetWindow ? SWELL_GetWindow(h, rel) : nullptr; }
static bool nkiGetRect(HWND h, RECT *r)
{
  if (!SWELL_GetWindowRect) return false;
  SWELL_GetWindowRect(h, r);
  return true;
}
static bool nkiVisible(HWND h) { return SWELL_IsWindowVisible && SWELL_IsWindowVisible(h); }
static bool nkiDragPoint(HDROP d, POINT *p)
{
  if (!SWELL_DragQueryPoint) return false;
  SWELL_DragQueryPoint(d, p);
  return true;
}
static void nkiClientToScreen(HWND h, POINT *p)
{
  if (SWELL_ClientToScreen) SWELL_ClientToScreen(h, p);
}
static bool nkiIsTcpClass(HWND h)
{
  if (!SWELL_GetClassName) return false;
  char buf[64];
  buf[0] = 0;
  SWELL_GetClassName(h, buf, sizeof(buf));
  return strcmp(buf, "REAPERTCPDisplay") == 0;
}
static void nkiAcceptFiles(HWND h)
{
  if (SWELL_DragAcceptFiles) { SWELL_DragAcceptFiles(h, 1); g_acceptHow = "swell"; return; }
  // REAPER's SWELL does not publish DragAcceptFiles (checked against the binary: every other
  // name we look up is there, that one is not), so the lookup above is null and asking SWELL
  // to accept files is a no-op - the TCP never gets a drag at all, and REAPER's own handler
  // takes the .nki and fails to import it as media.
  //
  // An HWND is an NSView* here, and SWELL's performDragOperation: turns a drop into
  // WM_DROPFILES for whatever wndproc sits on the view - ours. So register the view directly.
  // MEASURED: registering the view does make macOS offer it the drag, but REAPERTCPDisplay
  // implements no dragging methods, so nothing turns it into WM_DROPFILES - and the drag no
  // longer reaches the ancestor REAPER was handling it on, which breaks ordinary file drops on
  // the TCP as well. Off unless asked for, until that ancestor is hooked properly instead.
  if (strcmp(GetExtState(SECTION, "tcpDragHook"), "1") != 0) {
    g_acceptHow = "off (ExtState Saxmand_NKI_Importer/tcpDragHook = 1 to try it)";
    return;
  }
  id view = (id)h;
  if (!view) { g_acceptHow = "no view"; return; }
  if (!respondsTo(view, "registerForDraggedTypes:")) {
    g_acceptHow = "view has no registerForDraggedTypes:";
    return;
  }
  id type = ((id (*)(id, SEL, const char *))objc_msgSend)(
    cls("NSString"), sel_registerName("stringWithUTF8String:"), "NSFilenamesPboardType");
  id types = ((id (*)(id, SEL, id))objc_msgSend)(
    cls("NSArray"), sel_registerName("arrayWithObject:"), type);
  if (!types) { g_acceptHow = "could not build the type list"; return; }
  ((void (*)(id, SEL, id))objc_msgSend)(view, sel_registerName("registerForDraggedTypes:"), types);
  g_acceptHow = "objc registerForDraggedTypes:";
}
#endif

#ifndef GW_HWNDNEXT // not part of the minimal SWELL types reaper_plugin.h brings in
#define GW_HWNDNEXT 2
#define GW_CHILD 5
#endif

// macOS screen coordinates can come out bottom-up; vertical math below wants top < bottom.
static void nkiNormRect(RECT *r)
{
  if (r->top > r->bottom) {
    auto t = r->top;
    r->top = r->bottom;
    r->bottom = t;
  }
}

// ---------------------------------------------------------------- drop handling

// Instruments (.nki) and multis (.nkm).
static bool isKontaktFile(const std::string &fn)
{
  if (fn.size() <= 4) return false;
  std::string ext = fn.substr(fn.size() - 4);
  for (char &c : ext) c = (char)tolower((unsigned char)c);
  return ext == ".nki" || ext == ".nkm";
}

// Folder search, as in the scripts (nki_common.lua): skip Samples and hidden folders, limit
// the depth - and, since this runs inside the drop, stop after FOLDER_BUDGET folders (a big
// sample library dropped for REAPER to import is then left alone quickly).
static const int FOLDER_MAX_DEPTH = 8;
static const int FOLDER_BUDGET = 2000;

static bool skipFolder(const std::string &name)
{
  std::string lower = name;
  for (char &c : lower) c = (char)tolower((unsigned char)c);
  return lower == "samples" || name.empty() || name[0] == '.';
}

// Whether `dir` is a folder with Kontakt files in it or its subfolders (false for a file).
static bool containsKontaktFiles(const std::string &dir, int depth, int &budget)
{
  if (--budget < 0) return false;
  EnumerateFiles(dir.c_str(), -1); // re-read instead of REAPER's cached listing
  for (int i = 0; const char *fn = EnumerateFiles(dir.c_str(), i); i++) {
    if (isKontaktFile(fn)) return true;
  }
  if (depth <= 1) return false;
  std::vector<std::string> subdirs;
  EnumerateSubdirectories(dir.c_str(), -1);
  for (int i = 0; const char *sub = EnumerateSubdirectories(dir.c_str(), i); i++) subdirs.push_back(sub);
  for (const std::string &sub : subdirs) {
    if (!skipFolder(sub) && containsKontaktFiles(dir + PATH_SEP + sub, depth - 1, budget)) return true;
  }
  return false;
}

static bool isKontaktDrop(std::string &fn)
{
  if (isKontaktFile(fn)) return true;
  while (fn.size() > 1 && (fn.back() == '/' || fn.back() == '\\')) fn.pop_back();
  int budget = FOLDER_BUDGET;
  return containsKontaktFiles(fn, FOLDER_MAX_DEPTH, budget);
}

static void queueFiles(const std::vector<std::string> &files)
{
  std::string queue = GetExtState(SECTION, QUEUE_KEY);
  for (const std::string &fn : files) {
    if (!queue.empty()) queue += "\n";
    queue += fn;
  }
  SetExtState(SECTION, QUEUE_KEY, queue.c_str(), false);
  if (strcmp(GetExtState(SECTION, "busy"), "1") != 0) g_runPending = true;
}

// Looks for the import script under `dir`, `depth` folder levels deep (ReaPack installs into
// Scripts/<repository>/<category>/). Lists each folder fully before recursing, since REAPER
// caches only one listing at a time.
static std::string findScript(const std::string &dir, int depth)
{
  for (int i = 0; const char *fn = EnumerateFiles(dir.c_str(), i); i++) {
    if (strcmp(fn, SCRIPT_NAME) == 0) return dir + PATH_SEP + fn;
  }
  if (depth == 0) return "";
  std::vector<std::string> subdirs;
  for (int i = 0; const char *sub = EnumerateSubdirectories(dir.c_str(), i); i++) subdirs.push_back(sub);
  for (const std::string &sub : subdirs) {
    std::string found = findScript(dir + PATH_SEP + sub, depth - 1);
    if (!found.empty()) return found;
  }
  return "";
}

// Starts the import script (registering it as an action if needed). Not done from inside
// the drop handler, so REAPER finishes the drop first. Uses the location the scripts store in
// ExtState "importScript" whenever one of them runs, else searches REAPER's Scripts folder.
static void runImportScript()
{
  std::string path = GetExtState(SECTION, "importScript");
  int cmd = path.empty() ? 0 : AddRemoveReaScript(true, 0, path.c_str(), true);
  if (!cmd) {
    path = findScript(std::string(GetResourcePath()) + PATH_SEP + "Scripts", 3);
    if (!path.empty()) cmd = AddRemoveReaScript(true, 0, path.c_str(), true);
    if (cmd) SetExtState(SECTION, "importScript", path.c_str(), true);
  }
  if (cmd) {
    Main_OnCommand(cmd, 0);
    return;
  }
  // drop the queued files, so they don't get imported by surprise on a later drop
  SetExtState(SECTION, QUEUE_KEY, "", false);
  ShowConsoleMsg((std::string("NKI Importer ext: could not find \"") + SCRIPT_NAME +
    "\" in REAPER's Scripts folder - the dropped Kontakt files were ignored.\n").c_str());
}

// Shared by the arrange and TCP hooks. True = the drop was all Kontakt files and has
// been fully handled (swallow the message); false = pass it on, with the Kontakt files
// removed from the list if it was mixed.
static bool handleDropMsg(HDROP drop)
{
  std::vector<std::string> all = dropFiles(drop), kontakt, other;
  for (const std::string &fn : all) {
    std::string path = fn;
    if (isKontaktDrop(path)) kontakt.push_back(path);
    else other.push_back(fn);
  }
  if (kontakt.empty()) return false;
  queueFiles(kontakt);
  if (other.empty()) {
    DragFinish(drop); // what REAPER's own handler would do
    return true;
  }
  if (!rewriteDrop(drop, all[0], other))
    ShowConsoleMsg("NKI Importer ext: could not remove the Kontakt files from a mixed drop\n");
  return false;
}

static LRESULT CALLBACK arrangeProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam)
{
  if (msg == WM_DROPFILES) {
    g_dropsArrange++;
    if (handleDropMsg((HDROP)wParam)) return 0;
  }
  return callPrevProc(hwnd, msg, wParam, lParam);
}

static HWND g_tcp;
static WNDPROC g_prevTcpProc;
static int g_tcpTries;


static LRESULT CALLBACK tcpProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam)
{
  if (msg == WM_DROPFILES) {
    g_dropsTcp++;
    if (handleDropMsg((HDROP)wParam)) return 0;
  }
#ifdef _WIN32
  return CallWindowProcW(g_prevTcpProc, hwnd, msg, wParam, lParam);
#else
  return g_prevTcpProc(hwnd, msg, wParam, lParam);
#endif
}

// The TCP: a visible pane sitting flush against the arrange view's left or right edge
// and spanning most of its height. Found by geometry rather than by class name or
// control ID, so it holds on both platforms, every theme, and "TCP on right" layouts.
// Ties go to the deeper window: drops are delivered to the pane itself, not a holder.
static bool g_bestIsTcpClass;

static void findTcpIn(HWND parent, const RECT &arr, HWND &best, long &bestOverlap, int depth)
{
  if (!parent || depth > 5) return;
  for (HWND h = nkiGetWindow(parent, GW_CHILD); h; h = nkiGetWindow(h, GW_HWNDNEXT)) {
    if (h == g_arrange) continue;
    RECT r;
    if (nkiVisible(h) && nkiGetRect(h, &r)) {
      nkiNormRect(&r);
      long overlap = (r.bottom < arr.bottom ? r.bottom : arr.bottom) - (r.top > arr.top ? r.top : arr.top);
      long height = arr.bottom - arr.top;
      long width = r.right - r.left;
      long dLeft = r.right - arr.left;
      if (dLeft < 0) dLeft = -dLeft;
      long dRight = r.left - arr.right;
      if (dRight < 0) dRight = -dRight;
      if ((dLeft <= 40 || dRight <= 40) && width >= 40 && height > 0
        && overlap * 2 >= height) {
        const bool isClass = nkiIsTcpClass(h);
        if (isClass && !g_bestIsTcpClass) { // a named TCP beats any amount of overlap
          best = h;
          bestOverlap = overlap;
          g_bestIsTcpClass = true;
        } else if (isClass == g_bestIsTcpClass && overlap >= bestOverlap) {
          best = h;
          bestOverlap = overlap;
        }
      }
    }
    findTcpIn(h, arr, best, bestOverlap, depth + 1);
  }
}

// Which view above the TCP actually takes file drops: the one to hook, since it already
// implements the dragging protocol and its implementation can be called through to.
static void surveyDragChain(HWND tcp)
{
#ifndef _WIN32
  std::string out;
  id v = (id)tcp;
  for (int depth = 0; v && depth < 12; depth++) {
    const char *cn = object_getClassName(v);
    long n = -1;
    if (respondsTo(v, "registeredDraggedTypes")) {
      id types = ((id (*)(id, SEL))objc_msgSend)(v, sel_registerName("registeredDraggedTypes"));
      if (types) n = (long)((long (*)(id, SEL))objc_msgSend)(types, sel_registerName("count"));
    }
    char line[256];
    snprintf(line, sizeof(line), "%d %s types=%ld enter=%d perform=%d\n", depth,
      cn ? cn : "?", n, (int)respondsTo(v, "draggingEntered:"),
      (int)respondsTo(v, "performDragOperation:"));
    out += line;
    v = ((id (*)(id, SEL))objc_msgSend)(v, sel_registerName("superview"));
  }
  SetExtState(SECTION, "dragSurvey", out.c_str(), false);
#endif
}

// The TCP's own SWELL view implements the dragging methods but registers no types, so macOS
// never offers it a drag. An ancestor does register them - that is where REAPER receives TCP
// drops today (and where the "can't be loaded" came from). Hooking that one needs no ObjC
// registration of our own, takes nothing away from REAPER, and still sees the drop point.
#ifndef _WIN32
static HWND findDropAncestor(HWND tcp)
{
  id v = (id)tcp;
  for (int depth = 0; v && depth < 12; depth++) {
    if (depth > 0 && respondsTo(v, "registeredDraggedTypes")
      && respondsTo(v, "performDragOperation:")) {
      id types = ((id (*)(id, SEL))objc_msgSend)(v, sel_registerName("registeredDraggedTypes"));
      long n = types ? (long)((long (*)(id, SEL))objc_msgSend)(types, sel_registerName("count")) : 0;
      if (n > 0) return (HWND)v;
    }
    v = ((id (*)(id, SEL))objc_msgSend)(v, sel_registerName("superview"));
  }
  return nullptr;
}
#endif

// Was the drop inside the TCP? DragQueryPoint gives it in the receiving window's client
// coordinates, so it is lifted to the screen before testing against the TCP's own rect.
static bool dropWasOnTcp(HDROP drop)
{
  if (!g_tcp || !g_dropParent) return false;
  POINT pt;
  pt.x = pt.y = 0;
  if (!nkiDragPoint(drop, &pt)) return false;
  POINT origin;
  origin.x = origin.y = 0;
  nkiClientToScreen(g_dropParent, &origin);
  pt.x += origin.x;
  pt.y += origin.y;
  RECT r;
  if (!nkiGetRect(g_tcp, &r)) return false;
  nkiNormRect(&r);
  char buf[192];
  snprintf(buf, sizeof(buf), "raw=%d,%d origin=%d,%d lifted=%d,%d tcp=%d,%d..%d,%d",
    (int)(pt.x - origin.x), (int)(pt.y - origin.y), (int)origin.x, (int)origin.y,
    (int)pt.x, (int)pt.y, (int)r.left, (int)r.top, (int)r.right, (int)r.bottom);
  SetExtState(SECTION, "lastDropPoint", buf, false);
  return pt.x >= r.left && pt.x < r.right && pt.y >= r.top && pt.y < r.bottom;
}

static LRESULT CALLBACK dropParentProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam)
{
  if (msg == WM_DROPFILES) {
    g_dropsParent++;
    if (dropWasOnTcp((HDROP)wParam)) g_dropsParentMine++;
    if (handleDropMsg((HDROP)wParam)) return 0;
  }
#ifdef _WIN32
  return CallWindowProcW(g_prevParentProc, hwnd, msg, wParam, lParam);
#else
  return g_prevParentProc(hwnd, msg, wParam, lParam);
#endif
}

static void hookTcp()
{
  g_tcpTries++;
  RECT arr;
  if (!nkiGetRect(g_arrange, &arr)) return;
  nkiNormRect(&arr);
  HWND tcp = nullptr;
  long overlap = 0;
  g_bestIsTcpClass = false;
  findTcpIn(g_mainHwnd, arr, tcp, overlap, 0);
  if (!tcp) return;
  g_tcp = tcp;
  nkiAcceptFiles(tcp); // so the OS sends it WM_DROPFILES at all
  g_prevTcpProc = setWndProc(tcp, tcpProc);
  // SWELL only swaps GWL_WNDPROC on views that carry one. A null previous proc means the
  // subclass never took, and tcpProc will never be called however well the drag is accepted.
  g_tcpProcInstalled = g_prevTcpProc != nullptr;
  surveyDragChain(tcp);
#ifndef _WIN32
  HWND parent = findDropAncestor(tcp);
  if (parent) {
    g_dropParent = parent;
    g_prevParentProc = setWndProc(parent, dropParentProc);
    if (!g_prevParentProc) g_dropParent = nullptr; // the subclass did not take
  }
#endif
}

// REAPER timer: hooks the arrange view and TCP once they exist, and starts the script
// after a drop.
static void onTimer()
{
  if (!g_arrange) {
    g_arrange = GetDlgItem(g_mainHwnd, 1000);
    if (g_arrange) {
      g_prevArrangeProc = setWndProc(g_arrange, arrangeProc);
      g_arrangeProcInstalled = g_prevArrangeProc != nullptr;
    }
  }
  if (g_arrange && !g_tcp && g_tcpTries < 100) hookTcp();
  if (g_runPending) {
    g_runPending = false;
    runImportScript();
  }

  static std::string lastStatus;
  char buf[512];
  snprintf(buf, sizeof(buf),
    "arrange=%p proc=%d drops=%d | tcp=%p tries=%d proc=%d drops=%d | "
    "parent=%p drops=%d onTcp=%d | accept=%s",
    (void *)g_arrange, (int)g_arrangeProcInstalled, g_dropsArrange,
    (void *)g_tcp, g_tcpTries, (int)g_tcpProcInstalled, g_dropsTcp,
    (void *)g_dropParent, g_dropsParent, g_dropsParentMine, g_acceptHow);
  if (lastStatus != buf) {
    lastStatus = buf;
    SetExtState(SECTION, "hookStatus", buf, false);
  }
}

extern "C" REAPER_PLUGIN_DLL_EXPORT int REAPER_PLUGIN_ENTRYPOINT(REAPER_PLUGIN_HINSTANCE, reaper_plugin_info_t *rec)
{
  if (!rec) {
    // unload: restore the arrange view's window proc, withdraw the API
    if (plugin_register) {
      plugin_register("-timer", (void *)onTimer);
      plugin_register("-API_NKI_DropFile", (void *)NKI_DropFile);
      plugin_register("-APIvararg_NKI_DropFile", (void *)NKI_DropFile_vararg);
      plugin_register("-APIdef_NKI_DropFile", (void *)NKI_DropFile_def);
    }
    if (g_arrange && g_prevArrangeProc) setWndProc(g_arrange, g_prevArrangeProc);
    if (g_tcp && g_prevTcpProc) setWndProc(g_tcp, g_prevTcpProc);
    if (g_dropParent && g_prevParentProc) setWndProc(g_dropParent, g_prevParentProc);
    return 0;
  }
  if (rec->caller_version != REAPER_PLUGIN_VERSION) return 0;

  *(void **)&ShowConsoleMsg = rec->GetFunc("ShowConsoleMsg");
  *(void **)&GetExtState = rec->GetFunc("GetExtState");
  *(void **)&SetExtState = rec->GetFunc("SetExtState");
  *(void **)&GetResourcePath = rec->GetFunc("GetResourcePath");
  *(void **)&AddRemoveReaScript = rec->GetFunc("AddRemoveReaScript");
  *(void **)&Main_OnCommand = rec->GetFunc("Main_OnCommand");
  *(void **)&EnumerateFiles = rec->GetFunc("EnumerateFiles");
  *(void **)&EnumerateSubdirectories = rec->GetFunc("EnumerateSubdirectories");
  if (!ShowConsoleMsg || !GetExtState || !SetExtState || !GetResourcePath || !AddRemoveReaScript || !Main_OnCommand
    || !EnumerateFiles || !EnumerateSubdirectories)
    return 0;

  if (!initPlatform()) {
    ShowConsoleMsg("NKI Importer ext: SWELL functions not available, not loaded\n");
    return 0;
  }

  plugin_register = rec->Register;
  g_mainHwnd = rec->hwnd_main;
  plugin_register("timer", (void *)onTimer);

  // The synthetic-drop API (NKI_DropFile), for the scripts' hidden imports.
  *(void **)&TrackFX_GetFloatingWindow = rec->GetFunc("TrackFX_GetFloatingWindow");
  if (TrackFX_GetFloatingWindow) {
    plugin_register("API_NKI_DropFile", (void *)NKI_DropFile);
    plugin_register("APIvararg_NKI_DropFile", (void *)NKI_DropFile_vararg);
    plugin_register("APIdef_NKI_DropFile", (void *)NKI_DropFile_def);
  }

  SetExtState(SECTION, "extVersion", VERSION, false);
  return 1;
}
