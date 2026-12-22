//! 화면이 쓰는 Win32·GDI+ 선언. std 에 없는 것만 손으로 적는다.
pub const HWND = *opaque {};
pub const HDC = *opaque {};
pub const HICON = *opaque {};
pub const HMENU = *opaque {};
pub const HBITMAP = *opaque {};
pub const HGDIOBJ = *anyopaque;
pub const HINSTANCE = *opaque {};
pub const HANDLE = *anyopaque;
pub const HMONITOR = *opaque {};
pub const HKEY = *opaque {};
pub const WPARAM = usize;
pub const LPARAM = isize;
pub const LRESULT = isize;
pub const WNDPROC = *const fn (HWND, u32, WPARAM, LPARAM) callconv(.winapi) LRESULT;

pub const RECT = extern struct { left: i32 = 0, top: i32 = 0, right: i32 = 0, bottom: i32 = 0 };
pub const POINT = extern struct { x: i32 = 0, y: i32 = 0 };
pub const MSG = extern struct { hwnd: ?HWND, message: u32, wParam: WPARAM, lParam: LPARAM, time: u32, pt: POINT, private: u32 };
pub const PAINTSTRUCT = extern struct { hdc: HDC, fErase: i32, rcPaint: RECT, fRestore: i32, fIncUpdate: i32, rgbReserved: [32]u8 };
pub const WNDCLASSEXW = extern struct {
    cbSize: u32 = @sizeOf(WNDCLASSEXW),
    style: u32 = 0,
    lpfnWndProc: WNDPROC,
    cbClsExtra: i32 = 0,
    cbWndExtra: i32 = 0,
    hInstance: ?HINSTANCE = null,
    hIcon: ?HICON = null,
    hCursor: ?*anyopaque = null,
    hbrBackground: ?*anyopaque = null,
    lpszMenuName: ?[*:0]const u16 = null,
    lpszClassName: [*:0]const u16,
    hIconSm: ?HICON = null,
};
pub const TRACKMOUSEEVENT = extern struct { cbSize: u32 = @sizeOf(TRACKMOUSEEVENT), dwFlags: u32, hwndTrack: HWND, dwHoverTime: u32 = 0 };
pub const MONITORINFO = extern struct { cbSize: u32 = @sizeOf(MONITORINFO), rcMonitor: RECT = .{}, rcWork: RECT = .{}, dwFlags: u32 = 0 };
pub const GUID = extern struct { a: u32 = 0, b: u16 = 0, c: u16 = 0, d: [8]u8 = @splat(0) };
pub const NOTIFYICONDATAW = extern struct {
    cbSize: u32 = @sizeOf(NOTIFYICONDATAW),
    hWnd: HWND,
    uID: u32 = 1,
    uFlags: u32 = 0,
    uCallbackMessage: u32 = 0,
    hIcon: ?HICON = null,
    szTip: [128]u16 = @splat(0),
    dwState: u32 = 0,
    dwStateMask: u32 = 0,
    szInfo: [256]u16 = @splat(0),
    uVersion: u32 = 0,
    szInfoTitle: [64]u16 = @splat(0),
    dwInfoFlags: u32 = 0,
    guidItem: GUID = .{},
    hBalloonIcon: ?HICON = null,
};
pub const NOTIFYICONIDENTIFIER = extern struct { cbSize: u32 = @sizeOf(NOTIFYICONIDENTIFIER), hWnd: HWND, uID: u32 = 1, guidItem: GUID = .{} };
pub const BITMAPINFOHEADER = extern struct {
    biSize: u32 = @sizeOf(BITMAPINFOHEADER),
    biWidth: i32,
    biHeight: i32,
    biPlanes: u16 = 1,
    biBitCount: u16 = 32,
    biCompression: u32 = 0,
    biSizeImage: u32 = 0,
    biXPelsPerMeter: i32 = 0,
    biYPelsPerMeter: i32 = 0,
    biClrUsed: u32 = 0,
    biClrImportant: u32 = 0,
};
pub const BITMAPINFO = extern struct { bmiHeader: BITMAPINFOHEADER, bmiColors: [1]u32 = .{0} };

pub const WM_DESTROY = 0x0002;
pub const WM_ACTIVATE = 0x0006;
pub const WM_PAINT = 0x000F;
pub const WM_ERASEBKGND = 0x0014;
pub const WM_SETTINGCHANGE = 0x001A;
pub const WM_SETCURSOR = 0x0020;
pub const WM_CONTEXTMENU = 0x007B;
pub const WM_KEYDOWN = 0x0100;
pub const WM_COMMAND = 0x0111;
pub const WM_TIMER = 0x0113;
pub const WM_MOUSEMOVE = 0x0200;
pub const WM_LBUTTONUP = 0x0202;
pub const WM_LBUTTONDBLCLK = 0x0203;
pub const WM_MOUSELEAVE = 0x02A3;
pub const WM_DPICHANGED = 0x02E0;
pub const WM_APP = 0x8000;
pub const NIN_SELECT = 0x0400;
pub const NIN_KEYSELECT = 0x0401;

pub const WS_POPUP = 0x80000000;
pub const WS_EX_TOOLWINDOW = 0x00000080;
pub const WS_EX_TOPMOST = 0x00000008;
pub const CS_DBLCLKS = 0x0008;
pub const CS_DROPSHADOW = 0x00020000;
pub const SW_HIDE = 0;
pub const SW_SHOW = 5;
pub const SWP_NOZORDER = 0x0004;
pub const SWP_NOACTIVATE = 0x0010;
pub const SWP_SHOWWINDOW = 0x0040;
pub const HWND_TOPMOST: ?HWND = @ptrFromInt(@as(usize, @bitCast(@as(isize, -1))));
pub const WA_INACTIVE = 0;
pub const TME_LEAVE = 0x00000002;
pub const IDC_ARROW: usize = 32512;
pub const IDC_HAND: usize = 32649;
pub const MF_STRING = 0x0000;
pub const MF_GRAYED = 0x0001;
pub const MF_CHECKED = 0x0008;
pub const MF_SEPARATOR = 0x0800;
pub const TPM_RETURNCMD = 0x0100;
pub const TPM_RIGHTBUTTON = 0x0002;
pub const NIM_ADD = 0;
pub const NIM_MODIFY = 1;
pub const NIM_DELETE = 2;
pub const NIM_SETVERSION = 4;
pub const NIF_MESSAGE = 0x1;
pub const NIF_ICON = 0x2;
pub const NIF_TIP = 0x4;
pub const NIF_SHOWTIP = 0x80;
pub const SM_CXSMICON = 49;
pub const DI_NORMAL = 3;
pub const MONITOR_DEFAULTTONEAREST = 2;
pub const SRCCOPY = 0x00CC0020;
pub const GENERIC_READ = 0x80000000;
pub const GENERIC_WRITE = 0x40000000;
pub const OPEN_EXISTING = 3;
pub const SECURITY_SQOS_PRESENT = 0x00100000;
pub const SECURITY_IDENTIFICATION = 0x00010000;
pub const INVALID_HANDLE_VALUE: HANDLE = @ptrFromInt(~@as(usize, 0));
pub const ERROR_ALREADY_EXISTS = 183;
pub const HKEY_CURRENT_USER: HKEY = @ptrFromInt(0x80000001);
pub const RRF_RT_REG_DWORD = 0x00000010;
pub const RRF_RT_REG_SZ = 0x00000002;
pub const REG_SZ = 1;

pub extern "user32" fn RegisterClassExW(*const WNDCLASSEXW) callconv(.winapi) u16;
pub extern "user32" fn CreateWindowExW(ex: u32, class: [*:0]const u16, title: [*:0]const u16, style: u32, x: i32, y: i32, w: i32, h: i32, parent: ?HWND, menu: ?HMENU, inst: ?HINSTANCE, param: ?*anyopaque) callconv(.winapi) ?HWND;
pub extern "user32" fn DefWindowProcW(HWND, u32, WPARAM, LPARAM) callconv(.winapi) LRESULT;
pub extern "user32" fn GetMessageW(*MSG, ?HWND, u32, u32) callconv(.winapi) i32;
pub extern "user32" fn TranslateMessage(*const MSG) callconv(.winapi) i32;
pub extern "user32" fn DispatchMessageW(*const MSG) callconv(.winapi) LRESULT;
pub extern "user32" fn PostQuitMessage(i32) callconv(.winapi) void;
pub extern "user32" fn PostMessageW(HWND, u32, WPARAM, LPARAM) callconv(.winapi) i32;
pub extern "user32" fn ShowWindow(HWND, i32) callconv(.winapi) i32;
pub extern "user32" fn IsWindowVisible(HWND) callconv(.winapi) i32;
pub extern "user32" fn SetWindowPos(HWND, ?HWND, i32, i32, i32, i32, u32) callconv(.winapi) i32;
pub extern "user32" fn InvalidateRect(HWND, ?*const RECT, i32) callconv(.winapi) i32;
pub extern "user32" fn BeginPaint(HWND, *PAINTSTRUCT) callconv(.winapi) ?HDC;
pub extern "user32" fn EndPaint(HWND, *const PAINTSTRUCT) callconv(.winapi) i32;
pub extern "user32" fn GetClientRect(HWND, *RECT) callconv(.winapi) i32;
pub extern "user32" fn SetTimer(HWND, usize, u32, ?*anyopaque) callconv(.winapi) usize;
pub extern "user32" fn TrackMouseEvent(*TRACKMOUSEEVENT) callconv(.winapi) i32;
pub extern "user32" fn SetForegroundWindow(HWND) callconv(.winapi) i32;
pub extern "user32" fn GetCursorPos(*POINT) callconv(.winapi) i32;
pub extern "user32" fn CreatePopupMenu() callconv(.winapi) ?HMENU;
pub extern "user32" fn AppendMenuW(HMENU, u32, usize, ?[*:0]const u16) callconv(.winapi) i32;
pub extern "user32" fn TrackPopupMenu(HMENU, u32, i32, i32, i32, HWND, ?*const RECT) callconv(.winapi) i32;
pub extern "user32" fn DestroyMenu(HMENU) callconv(.winapi) i32;
pub extern "user32" fn LoadCursorW(?HINSTANCE, usize) callconv(.winapi) ?*anyopaque;
pub extern "user32" fn SetCursor(?*anyopaque) callconv(.winapi) ?*anyopaque;
pub extern "user32" fn GetDpiForWindow(HWND) callconv(.winapi) u32;
pub extern "user32" fn GetDpiForSystem() callconv(.winapi) u32;
pub extern "user32" fn MonitorFromRect(*const RECT, u32) callconv(.winapi) ?HMONITOR;
pub extern "user32" fn GetMonitorInfoW(HMONITOR, *MONITORINFO) callconv(.winapi) i32;
pub extern "user32" fn DestroyIcon(HICON) callconv(.winapi) i32;
pub extern "user32" fn DrawIconEx(HDC, i32, i32, HICON, i32, i32, u32, ?*anyopaque, u32) callconv(.winapi) i32;
pub extern "user32" fn PrivateExtractIconsW(file: [*:0]const u16, index: i32, cx: i32, cy: i32, icons: *?HICON, ids: ?*u32, n: u32, flags: u32) callconv(.winapi) u32;
pub extern "user32" fn GetSystemMetricsForDpi(i32, u32) callconv(.winapi) i32;
pub extern "user32" fn FindWindowW(?[*:0]const u16, ?[*:0]const u16) callconv(.winapi) ?HWND;
pub extern "user32" fn FindWindowExW(?HWND, ?HWND, ?[*:0]const u16, ?[*:0]const u16) callconv(.winapi) ?HWND;
pub extern "user32" fn AllowSetForegroundWindow(u32) callconv(.winapi) i32;
pub const ASFW_ANY: u32 = 0xFFFFFFFF;
pub extern "user32" fn RegisterWindowMessageW([*:0]const u16) callconv(.winapi) u32;
pub extern "user32" fn GetDC(?HWND) callconv(.winapi) ?HDC;
pub extern "user32" fn ReleaseDC(?HWND, HDC) callconv(.winapi) i32;

pub extern "kernel32" fn GetModuleHandleW(?[*:0]const u16) callconv(.winapi) ?HINSTANCE;
pub extern "kernel32" fn CreateMutexW(?*anyopaque, i32, [*:0]const u16) callconv(.winapi) ?HANDLE;
pub extern "kernel32" fn GetLastError() callconv(.winapi) u32;
pub extern "kernel32" fn GetModuleFileNameW(?HINSTANCE, [*]u16, u32) callconv(.winapi) u32;

pub extern "kernel32" fn CreateFileW([*:0]const u16, access: u32, share: u32, security: ?*anyopaque, disposition: u32, flags: u32, template: ?HANDLE) callconv(.winapi) HANDLE;
pub extern "kernel32" fn ReadFile(HANDLE, [*]u8, u32, *u32, ?*anyopaque) callconv(.winapi) i32;
pub extern "kernel32" fn WriteFile(HANDLE, [*]const u8, u32, *u32, ?*anyopaque) callconv(.winapi) i32;
pub extern "kernel32" fn PeekNamedPipe(HANDLE, ?[*]u8, u32, ?*u32, ?*u32, ?*u32) callconv(.winapi) i32;
pub extern "kernel32" fn CloseHandle(HANDLE) callconv(.winapi) i32;

pub extern "gdi32" fn CreateCompatibleDC(?HDC) callconv(.winapi) ?HDC;
pub extern "gdi32" fn CreateDIBSection(?HDC, *const BITMAPINFO, u32, *?*anyopaque, ?HANDLE, u32) callconv(.winapi) ?HBITMAP;
pub extern "gdi32" fn SelectObject(HDC, HGDIOBJ) callconv(.winapi) ?HGDIOBJ;
pub extern "gdi32" fn BitBlt(HDC, i32, i32, i32, i32, HDC, i32, i32, u32) callconv(.winapi) i32;
pub extern "gdi32" fn DeleteObject(HGDIOBJ) callconv(.winapi) i32;
pub extern "gdi32" fn DeleteDC(HDC) callconv(.winapi) i32;

pub extern "dwmapi" fn DwmSetWindowAttribute(HWND, u32, *const anyopaque, u32) callconv(.winapi) i32;
pub const DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
pub const DWMWA_WINDOW_CORNER_PREFERENCE = 33;
pub const DWMWCP_ROUND: u32 = 2;

pub extern "shell32" fn Shell_NotifyIconW(u32, *NOTIFYICONDATAW) callconv(.winapi) i32;
pub extern "shell32" fn Shell_NotifyIconGetRect(*const NOTIFYICONIDENTIFIER, *RECT) callconv(.winapi) i32;
pub extern "shell32" fn ShellExecuteW(?HWND, ?[*:0]const u16, [*:0]const u16, ?[*:0]const u16, ?[*:0]const u16, i32) callconv(.winapi) ?*anyopaque;

pub extern "advapi32" fn RegGetValueW(HKEY, ?[*:0]const u16, [*:0]const u16, u32, ?*u32, ?*anyopaque, ?*u32) callconv(.winapi) i32;
pub extern "advapi32" fn RegSetKeyValueW(HKEY, ?[*:0]const u16, ?[*:0]const u16, u32, ?*const anyopaque, u32) callconv(.winapi) i32;
pub extern "advapi32" fn RegDeleteKeyValueW(HKEY, ?[*:0]const u16, ?[*:0]const u16) callconv(.winapi) i32;

// GDI+ 평면 API
pub const GpGraphics = opaque {};
pub const GpBrush = opaque {};
pub const GpPen = opaque {};
pub const GpPath = opaque {};
pub const GpFont = opaque {};
pub const GpFontFamily = opaque {};
pub const GpStringFormat = opaque {};
pub const GpBitmap = opaque {};
pub const PointF = extern struct { x: f32, y: f32 };
pub const RectF = extern struct { x: f32, y: f32, w: f32, h: f32 };
pub const GdiplusStartupInput = extern struct { version: u32 = 1, callback: ?*anyopaque = null, no_thread: i32 = 0, no_codecs: i32 = 0 };

pub extern "gdiplus" fn GdiplusStartup(*usize, *const GdiplusStartupInput, ?*anyopaque) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreateFromHDC(HDC, *?*GpGraphics) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDeleteGraphics(*GpGraphics) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipFlush(*GpGraphics, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetSmoothingMode(*GpGraphics, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetPixelOffsetMode(*GpGraphics, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetTextRenderingHint(*GpGraphics, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipGraphicsClear(*GpGraphics, u32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreateSolidFill(u32, *?*GpBrush) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreateLineBrush(*const PointF, *const PointF, u32, u32, i32, *?*GpBrush) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDeleteBrush(*GpBrush) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreatePen1(u32, f32, i32, *?*GpPen) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetPenStartCap(*GpPen, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetPenEndCap(*GpPen, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetPenLineJoin(*GpPen, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDeletePen(*GpPen) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDrawLines(*GpGraphics, *GpPen, [*]const PointF, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDrawLine(*GpGraphics, *GpPen, f32, f32, f32, f32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDrawPath(*GpGraphics, *GpPen, *GpPath) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreatePath(i32, *?*GpPath) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDeletePath(*GpPath) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipAddPathArc(*GpPath, f32, f32, f32, f32, f32, f32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipClosePathFigure(*GpPath) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipFillPath(*GpGraphics, *GpBrush, *GpPath) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipFillEllipse(*GpGraphics, *GpBrush, f32, f32, f32, f32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipFillRectangle(*GpGraphics, *GpBrush, f32, f32, f32, f32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreateFontFamilyFromName([*:0]const u16, ?*anyopaque, *?*GpFontFamily) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDeleteFontFamily(*GpFontFamily) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreateFont(*GpFontFamily, f32, i32, i32, *?*GpFont) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDeleteFont(*GpFont) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreateStringFormat(i32, u16, *?*GpStringFormat) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDeleteStringFormat(*GpStringFormat) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetStringFormatAlign(*GpStringFormat, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetStringFormatLineAlign(*GpStringFormat, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetStringFormatTrimming(*GpStringFormat, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipSetStringFormatFlags(*GpStringFormat, i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDrawString(*GpGraphics, [*]const u16, i32, *GpFont, *const RectF, ?*GpStringFormat, *GpBrush) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipMeasureString(*GpGraphics, [*]const u16, i32, *GpFont, *const RectF, ?*GpStringFormat, *RectF, ?*i32, ?*i32) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreateBitmapFromScan0(i32, i32, i32, i32, ?*anyopaque, *?*GpBitmap) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipGetImageGraphicsContext(*GpBitmap, *?*GpGraphics) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipCreateHICONFromBitmap(*GpBitmap, *?HICON) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDisposeImage(*GpBitmap) callconv(.winapi) i32;
pub const PixelFormat32bppARGB = 0x26200A;

/// COM IStream — 쓰는 것은 Release 하나라 앞 세 칸만 둔다.
pub const IStream = extern struct {
    vtbl: *const extern struct {
        QueryInterface: *const anyopaque,
        AddRef: *const anyopaque,
        Release: *const fn (*IStream) callconv(.winapi) u32,
    },
};
pub extern "shlwapi" fn SHCreateMemStream(?[*]const u8, u32) callconv(.winapi) ?*IStream;
pub extern "gdiplus" fn GdipCreateBitmapFromStream(*IStream, *?*GpBitmap) callconv(.winapi) i32;
pub extern "gdiplus" fn GdipDrawImageRect(*GpGraphics, *GpBitmap, f32, f32, f32, f32) callconv(.winapi) i32;
