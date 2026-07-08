[CmdletBinding()]
param(
    [string]$TemplatePath = '',
    [string]$WindowTitlePattern = '',
    [double]$MinScore = 12.0,
    [int]$SettleMs = 300,
    [int]$IntervalSeconds = 3,
    [int]$CooldownSeconds = 8,
    [int]$MaxClicks = 0,
    [switch]$Once,
    [switch]$DryRun,
    [switch]$NoUiAutomation,
    [switch]$AllowActivate,
    [switch]$AllowAnyPosition,
    [switch]$ListWindows
)

$ErrorActionPreference = 'Stop'
$script:SendLabel = -join ([char]0x53D1, [char]0x9001)

if ($IntervalSeconds -lt 1) {
    $IntervalSeconds = 1
}
if ($CooldownSeconds -lt 0) {
    $CooldownSeconds = 0
}
if ($MaxClicks -lt 0) {
    $MaxClicks = 0
}

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

if (-not ([System.Management.Automation.PSTypeName]'WechatAutomation.NativeMethods').Type) {
    Add-Type -ReferencedAssemblies 'System.Drawing.dll' -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;

namespace WechatAutomation
{
    public sealed class WindowInfo
    {
        public IntPtr Handle { get; set; }
        public string Title { get; set; }
        public string ClassName { get; set; }
        public int ProcessId { get; set; }
        public string ProcessName { get; set; }
        public Rectangle Rect { get; set; }

        public override string ToString()
        {
            return String.Format("0x{0:X} {1} [{2}] {3}", Handle.ToInt64(), ProcessName, ClassName, Title);
        }
    }

    public sealed class ButtonCandidate
    {
        public int X { get; set; }
        public int Y { get; set; }
        public int Width { get; set; }
        public int Height { get; set; }
        public int CenterX { get; set; }
        public int CenterY { get; set; }
        public int GreenPixels { get; set; }
        public int WhitePixels { get; set; }
        public double Score { get; set; }

        public override string ToString()
        {
            return String.Format("x={0}, y={1}, w={2}, h={3}, center=({4},{5}), green={6}, white={7}, score={8:F2}",
                X, Y, Width, Height, CenterX, CenterY, GreenPixels, WhitePixels, Score);
        }
    }

    public static class NativeMethods
    {
        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll")]
        public static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("user32.dll")]
        public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern bool SetCursorPos(int X, int Y);

        [DllImport("user32.dll")]
        public static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, UIntPtr dwExtraInfo);

        [DllImport("user32.dll")]
        public static extern bool SetProcessDPIAware();

        public const int SW_RESTORE = 9;
        public const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
        public const uint MOUSEEVENTF_LEFTUP = 0x0004;

        [StructLayout(LayoutKind.Sequential)]
        public struct RECT
        {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        public static List<WindowInfo> EnumTopLevelWindows()
        {
            var result = new List<WindowInfo>();
            EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
            {
                if (!IsWindowVisible(hWnd))
                    return true;

                RECT r;
                if (!GetWindowRect(hWnd, out r))
                    return true;

                int width = r.Right - r.Left;
                int height = r.Bottom - r.Top;
                if (width <= 0 || height <= 0)
                    return true;

                int titleLength = Math.Max(GetWindowTextLength(hWnd), 0);
                var titleBuilder = new StringBuilder(titleLength + 1);
                GetWindowText(hWnd, titleBuilder, titleBuilder.Capacity);

                var classBuilder = new StringBuilder(256);
                GetClassName(hWnd, classBuilder, classBuilder.Capacity);

                uint pid;
                GetWindowThreadProcessId(hWnd, out pid);
                string processName = "";
                try
                {
                    processName = Process.GetProcessById((int)pid).ProcessName;
                }
                catch
                {
                    processName = "";
                }

                result.Add(new WindowInfo
                {
                    Handle = hWnd,
                    Title = titleBuilder.ToString(),
                    ClassName = classBuilder.ToString(),
                    ProcessId = (int)pid,
                    ProcessName = processName,
                    Rect = new Rectangle(r.Left, r.Top, width, height)
                });
                return true;
            }, IntPtr.Zero);
            return result;
        }
    }

    public static class GreenButtonDetector
    {
        public static List<ButtonCandidate> FindCandidates(Bitmap source, int expectedWidth, int expectedHeight, bool preferLowerRight)
        {
            if (source == null) throw new ArgumentNullException("source");
            if (expectedWidth <= 0) expectedWidth = 84;
            if (expectedHeight <= 0) expectedHeight = 36;

            using (Bitmap bitmap = source.PixelFormat == PixelFormat.Format32bppArgb
                ? (Bitmap)source.Clone()
                : source.Clone(new Rectangle(0, 0, source.Width, source.Height), PixelFormat.Format32bppArgb))
            {
                int width = bitmap.Width;
                int height = bitmap.Height;
                var rect = new Rectangle(0, 0, width, height);
                BitmapData data = bitmap.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                int stride = data.Stride;
                int bytes = Math.Abs(stride) * height;
                byte[] buffer = new byte[bytes];
                Marshal.Copy(data.Scan0, buffer, 0, bytes);
                bitmap.UnlockBits(data);

                byte[] mask = new byte[width * height];
                byte[] visited = new byte[width * height];
                for (int y = 0; y < height; y++)
                {
                    int row = y * stride;
                    for (int x = 0; x < width; x++)
                    {
                        int offset = row + x * 4;
                        int b = buffer[offset + 0];
                        int g = buffer[offset + 1];
                        int r = buffer[offset + 2];
                        if (IsWechatGreen(r, g, b))
                            mask[y * width + x] = 1;
                    }
                }

                int minW = Math.Max(35, (int)Math.Round(expectedWidth * 0.50));
                int maxW = Math.Max(minW + 1, (int)Math.Round(expectedWidth * 2.20));
                int minH = Math.Max(18, (int)Math.Round(expectedHeight * 0.50));
                int maxH = Math.Max(minH + 1, (int)Math.Round(expectedHeight * 2.20));

                var candidates = new List<ButtonCandidate>();
                int[] queue = new int[width * height];

                for (int start = 0; start < mask.Length; start++)
                {
                    if (mask[start] == 0 || visited[start] != 0)
                        continue;

                    int head = 0;
                    int tail = 0;
                    queue[tail++] = start;
                    visited[start] = 1;

                    int minX = width;
                    int minY = height;
                    int maxX = 0;
                    int maxY = 0;
                    int greenPixels = 0;

                    while (head < tail)
                    {
                        int p = queue[head++];
                        int px = p % width;
                        int py = p / width;

                        greenPixels++;
                        if (px < minX) minX = px;
                        if (px > maxX) maxX = px;
                        if (py < minY) minY = py;
                        if (py > maxY) maxY = py;

                        TryVisit(px - 1, py, width, height, mask, visited, queue, ref tail);
                        TryVisit(px + 1, py, width, height, mask, visited, queue, ref tail);
                        TryVisit(px, py - 1, width, height, mask, visited, queue, ref tail);
                        TryVisit(px, py + 1, width, height, mask, visited, queue, ref tail);
                    }

                    int boxW = maxX - minX + 1;
                    int boxH = maxY - minY + 1;
                    if (boxW < minW || boxW > maxW || boxH < minH || boxH > maxH)
                        continue;

                    double aspect = (double)boxW / (double)boxH;
                    if (aspect < 1.45 || aspect > 4.60)
                        continue;

                    double fillRatio = (double)greenPixels / (double)(boxW * boxH);
                    if (fillRatio < 0.45)
                        continue;

                    int centerX = minX + boxW / 2;
                    int centerY = minY + boxH / 2;
                    if (preferLowerRight && (centerX < width * 0.45 || centerY < height * 0.55))
                        continue;

                    int whitePixels = CountLightPixels(buffer, stride, width, height, minX, minY, boxW, boxH);
                    if (whitePixels < 8)
                        continue;

                    double shapePenalty = Math.Abs(Math.Log((double)boxW / expectedWidth)) + Math.Abs(Math.Log((double)boxH / expectedHeight));
                    double shapeScore = 6.0 / (1.0 + shapePenalty);
                    double whiteScore = Math.Min(4.0, whitePixels / 35.0);
                    double positionScore = preferLowerRight ? 4.0 * ((double)centerX / width) + 4.0 * ((double)centerY / height) : 2.0;
                    double score = fillRatio * 9.0 + shapeScore + whiteScore + positionScore;

                    candidates.Add(new ButtonCandidate
                    {
                        X = minX,
                        Y = minY,
                        Width = boxW,
                        Height = boxH,
                        CenterX = centerX,
                        CenterY = centerY,
                        GreenPixels = greenPixels,
                        WhitePixels = whitePixels,
                        Score = score
                    });
                }

                candidates.Sort((a, b) => b.Score.CompareTo(a.Score));
                return candidates;
            }
        }

        private static bool IsWechatGreen(int r, int g, int b)
        {
            return g >= 145 && g <= 230 &&
                   r >= 0 && r <= 85 &&
                   b >= 45 && b <= 170 &&
                   (g - r) >= 75 &&
                   (g - b) >= 35;
        }

        private static void TryVisit(int x, int y, int width, int height, byte[] mask, byte[] visited, int[] queue, ref int tail)
        {
            if (x < 0 || y < 0 || x >= width || y >= height)
                return;
            int idx = y * width + x;
            if (mask[idx] == 0 || visited[idx] != 0)
                return;
            visited[idx] = 1;
            queue[tail++] = idx;
        }

        private static int CountLightPixels(byte[] buffer, int stride, int imageWidth, int imageHeight, int x, int y, int w, int h)
        {
            int count = 0;
            int insetX = Math.Max(0, w / 8);
            int insetY = Math.Max(0, h / 8);
            int left = Math.Max(0, x + insetX);
            int top = Math.Max(0, y + insetY);
            int right = Math.Min(imageWidth, x + w - insetX);
            int bottom = Math.Min(imageHeight, y + h - insetY);

            for (int py = top; py < bottom; py++)
            {
                int row = py * stride;
                for (int px = left; px < right; px++)
                {
                    int offset = row + px * 4;
                    int b = buffer[offset + 0];
                    int g = buffer[offset + 1];
                    int r = buffer[offset + 2];
                    if (r >= 205 && g >= 205 && b >= 205)
                        count++;
                }
            }
            return count;
        }
    }
}
'@
}

try {
    [void][WechatAutomation.NativeMethods]::SetProcessDPIAware()
} catch {
    # DPI awareness is best effort.
}

function Get-WeChatWindows {
    $all = [WechatAutomation.NativeMethods]::EnumTopLevelWindows()
    $wechatPattern = '(?i)(wechat|weixin|wechatmainwnd)'

    $candidates = $all | Where-Object {
        $_.Rect.Width -ge 240 -and
        $_.Rect.Height -ge 160 -and
        (($_.ProcessName + ' ' + $_.ClassName + ' ' + $_.Title) -match $wechatPattern)
    }

    if ($WindowTitlePattern.Trim().Length -gt 0) {
        $candidates = $candidates | Where-Object { $_.Title -match $WindowTitlePattern }
    }

    @($candidates | Sort-Object @{ Expression = { $_.Rect.Width * $_.Rect.Height }; Descending = $true })
}

function Show-WindowList($windows) {
    $windows | ForEach-Object {
        [pscustomobject]@{
            Handle = ('0x{0:X}' -f $_.Handle.ToInt64())
            Process = $_.ProcessName
            PID = $_.ProcessId
            Class = $_.ClassName
            X = $_.Rect.Left
            Y = $_.Rect.Top
            Width = $_.Rect.Width
            Height = $_.Rect.Height
            Title = $_.Title
        }
    } | Format-Table -AutoSize
}

function Test-IsForegroundWindow($window) {
    $foreground = [WechatAutomation.NativeMethods]::GetForegroundWindow()
    return $foreground -eq $window.Handle
}

function Test-IsMinimizedWindow($window) {
    return [WechatAutomation.NativeMethods]::IsIconic($window.Handle)
}

function Bring-WindowFront($window) {
    if (-not $AllowActivate) {
        return $false
    }

    [void][WechatAutomation.NativeMethods]::ShowWindow($window.Handle, [WechatAutomation.NativeMethods]::SW_RESTORE)
    Start-Sleep -Milliseconds 100
    [void][WechatAutomation.NativeMethods]::SetForegroundWindow($window.Handle)
    Start-Sleep -Milliseconds $SettleMs
    return $true
}

function Invoke-ScreenClick([int]$x, [int]$y) {
    [void][WechatAutomation.NativeMethods]::SetCursorPos($x, $y)
    Start-Sleep -Milliseconds 60
    [WechatAutomation.NativeMethods]::mouse_event([WechatAutomation.NativeMethods]::MOUSEEVENTF_LEFTDOWN, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 40
    [WechatAutomation.NativeMethods]::mouse_event([WechatAutomation.NativeMethods]::MOUSEEVENTF_LEFTUP, 0, 0, 0, [UIntPtr]::Zero)
}

function Try-ClickByUiAutomation($window) {
    if ($NoUiAutomation) {
        return $false
    }

    try {
        Add-Type -AssemblyName UIAutomationClient
        Add-Type -AssemblyName UIAutomationTypes
    } catch {
        Write-Verbose "UI Automation assemblies are unavailable: $($_.Exception.Message)"
        return $false
    }

    try {
        $root = [System.Windows.Automation.AutomationElement]::FromHandle($window.Handle)
        if ($null -eq $root) {
            return $false
        }

        $elements = $root.FindAll(
            [System.Windows.Automation.TreeScope]::Descendants,
            [System.Windows.Automation.Condition]::TrueCondition
        )

        $matches = New-Object System.Collections.Generic.List[object]
        for ($i = 0; $i -lt $elements.Count; $i++) {
            $element = $elements.Item($i)
            $name = $element.Current.Name
            if ([string]::IsNullOrWhiteSpace($name)) {
                continue
            }

            $trimmed = $name.Trim()
            if (($trimmed -ne $script:SendLabel) -and ($trimmed -notmatch '(?i)\bsend\b')) {
                continue
            }

            $rect = $element.Current.BoundingRectangle
            if ($rect.Width -lt 30 -or $rect.Height -lt 18) {
                continue
            }

            if (-not $element.Current.IsEnabled) {
                continue
            }

            $matches.Add([pscustomobject]@{
                Element = $element
                Name = $trimmed
                X = [int]($rect.X + $rect.Width / 2)
                Y = [int]($rect.Y + $rect.Height / 2)
                Width = [int]$rect.Width
                Height = [int]$rect.Height
            })
        }

        if ($matches.Count -eq 0) {
            return $false
        }

        $chosen = $matches | Sort-Object @{ Expression = { $_.Y }; Descending = $true }, @{ Expression = { $_.X }; Descending = $true } | Select-Object -First 1
        Write-Host ("UIA match: name='{0}', center=({1},{2}), size={3}x{4}" -f $chosen.Name, $chosen.X, $chosen.Y, $chosen.Width, $chosen.Height)

        if ($DryRun) {
            Write-Host "DryRun: UI Automation match found; no click was sent."
            return $true
        }

        $invokePattern = $null
        if ($chosen.Element.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$invokePattern)) {
            try {
                $invokePattern.Invoke()
                Write-Host "Invoked the UI Automation match without activating WeChat."
                return $true
            } catch {
                Write-Verbose "UI Automation InvokePattern failed: $($_.Exception.Message)"
            }
        }

        if ((Test-IsForegroundWindow $window) -or (Bring-WindowFront $window)) {
            Invoke-ScreenClick $chosen.X $chosen.Y
            Write-Host "Clicked the UI Automation match with a screen click."
            return $true
        }

        Write-Host "UI Automation match found, but it cannot be invoked in the background. Skipping because -AllowActivate was not set."
        return $false
    } catch {
        Write-Verbose "UI Automation failed: $($_.Exception.Message)"
        return $false
    }
}

function Get-WindowScreenshot($window) {
    $rect = $window.Rect
    $bitmap = New-Object System.Drawing.Bitmap($rect.Width, $rect.Height, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $bitmap.Size, [System.Drawing.CopyPixelOperation]::SourceCopy)
        return $bitmap
    } finally {
        $graphics.Dispose()
    }
}

function Try-ClickByImage($window, [int]$expectedWidth, [int]$expectedHeight) {
    if (-not (Test-IsForegroundWindow $window)) {
        if (-not (Bring-WindowFront $window)) {
            Write-Host "Skipping image match because WeChat is not the foreground window. Use -AllowActivate to enable foreground image clicking."
            return $false
        }
    }

    if (Test-IsMinimizedWindow $window) {
        Write-Host "Skipping image match because the WeChat window is minimized."
        return $false
    }

    $bitmap = Get-WindowScreenshot $window
    try {
        $preferLowerRight = -not $AllowAnyPosition
        $candidates = [WechatAutomation.GreenButtonDetector]::FindCandidates($bitmap, $expectedWidth, $expectedHeight, $preferLowerRight)
        $candidates = @($candidates | Where-Object { $_.Score -ge $MinScore })

        if ($candidates.Count -eq 0) {
            Write-Host ("No image match in window: {0}" -f $window.Title)
            return $false
        }

        $best = $candidates[0]
        $screenX = [int]($window.Rect.Left + $best.CenterX)
        $screenY = [int]($window.Rect.Top + $best.CenterY)
        Write-Host ("Image match: {0}; screen=({1},{2})" -f $best.ToString(), $screenX, $screenY)

        if ($DryRun) {
            Write-Host "DryRun: image match found; no click was sent."
            return $true
        }

        Invoke-ScreenClick $screenX $screenY
        Write-Host "Clicked the image match."
        return $true
    } finally {
        $bitmap.Dispose()
    }
}

$expectedWidth = 84
$expectedHeight = 36
if ($TemplatePath.Trim().Length -gt 0 -and (Test-Path -LiteralPath $TemplatePath)) {
    $template = [System.Drawing.Image]::FromFile($TemplatePath)
    try {
        $expectedWidth = [int]$template.Width
        $expectedHeight = [int]$template.Height
        Write-Host ("Reference image loaded: {0} ({1}x{2})" -f $TemplatePath, $expectedWidth, $expectedHeight)
    } finally {
        $template.Dispose()
    }
} else {
    Write-Warning ("Reference image not found; using default send-button size {0}x{1}." -f $expectedWidth, $expectedHeight)
}

function Write-Log([string]$message) {
    Write-Host ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $message)
}

function Invoke-ScanOnce([int]$expectedWidth, [int]$expectedHeight) {
    $windows = Get-WeChatWindows

    if ($windows.Count -eq 0) {
        Write-Log "No WeChat window found."
        return [pscustomobject]@{
            FoundWindow = $false
            Clicked = $false
        }
    }

    Write-Log ("Found {0} WeChat candidate window(s)." -f $windows.Count)

    foreach ($window in $windows) {
        Write-Log ("Checking: process={0}, handle=0x{1:X}, rect={2}x{3}+{4}+{5}, title='{6}'" -f `
            $window.ProcessName, $window.Handle.ToInt64(), $window.Rect.Width, $window.Rect.Height, $window.Rect.Left, $window.Rect.Top, $window.Title)

        if (Try-ClickByUiAutomation $window) {
            return [pscustomobject]@{
                FoundWindow = $true
                Clicked = $true
            }
        }

        if (Try-ClickByImage $window $expectedWidth $expectedHeight) {
            return [pscustomobject]@{
                FoundWindow = $true
                Clicked = $true
            }
        }
    }

    return [pscustomobject]@{
        FoundWindow = $true
        Clicked = $false
    }
}

if ($ListWindows) {
    $windows = Get-WeChatWindows
    if ($windows.Count -eq 0) {
        Write-Host "No WeChat windows were found."
    } else {
        Show-WindowList $windows
    }
    exit 0
}

if ($Once) {
    $result = Invoke-ScanOnce $expectedWidth $expectedHeight
    if ($result.Clicked) {
        exit 0
    }
    if (-not $result.FoundWindow) {
        [Console]::Error.WriteLine("No WeChat window found. Open WeChat first, then run this script again.")
        exit 2
    }
    [Console]::Error.WriteLine("The send button was not found. Try opening the target chat, make sure the message box has text, then rerun. Use -DryRun to inspect safely.")
    exit 3
}

$clickCount = 0
Write-Log ("Watching WeChat every {0}s. Cooldown after a click: {1}s. Press Ctrl+C to stop." -f $IntervalSeconds, $CooldownSeconds)
if ($AllowActivate) {
    Write-Log "AllowActivate is enabled; the script may bring WeChat to the foreground for image matching."
} else {
    Write-Log "Background-safe mode is enabled; the script will not bring WeChat to the foreground."
}
if ($DryRun) {
    Write-Log "DryRun is enabled; matches will be reported but no click will be sent."
}
if ($MaxClicks -gt 0) {
    Write-Log ("The script will stop after {0} click(s)." -f $MaxClicks)
}

while ($true) {
    try {
        $result = Invoke-ScanOnce $expectedWidth $expectedHeight
        if ($result.Clicked) {
            $clickCount += 1
            Write-Log ("Matched send button. Total click count: {0}." -f $clickCount)

            if ($MaxClicks -gt 0 -and $clickCount -ge $MaxClicks) {
                Write-Log "MaxClicks reached; exiting."
                exit 0
            }

            if ($CooldownSeconds -gt 0) {
                Start-Sleep -Seconds $CooldownSeconds
                continue
            }
        } elseif ($result.FoundWindow) {
            Write-Log "Send button not found yet."
        }
    } catch {
        Write-Log ("Scan failed: {0}" -f $_.Exception.Message)
    }

    Start-Sleep -Seconds $IntervalSeconds
}
