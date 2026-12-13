// elishclk (2026-12-11, "C1"): CPU cluster + L3 clocks through the SM8250 EPSS registers.
// Under QualcommPEP (CpuPerformanceEnable 0) nothing scales the CPUs: UEFI leaves them at their
// minimum (pipa: gold/prime 710/845 MHz).  pipa's fix (docs GPU_ELISH_PORT.md): write the EPSS
// perf-state registers, Linux qcom-cpufreq-hw "epss" layout:
//   +0x000 enable (bit 0), +0x0B0 DCVS ctrl (bit 0 = per-core perf state), +0x100 + 4*i frequency
//   LUT (bits 31:30 source, 7:0 L value, freq = 19.2 MHz * L when source != 0, else 300 MHz),
//   +0x320 perf state (index into the LUT; per core +4*core when per-core).
// Domains: L3 0x18590000 (epss-l3), silver 0x18591000 (cpu0-3), gold 0x18592000 (cpu4-6),
// prime 0x18593000 (cpu7).  Targets (MHz, highest LUT entry <= target), pipa values by default:
// L3Mhz 1612, CpuSilverMhz 1804, CpuGoldMhz 2419, CpuPrimeMhz 2361.  0 = leave that domain alone.
// DriverEntry logs every LUT and the current perf states (read only).  A thread writes
// \SystemRoot\elish-clk.log, applies the targets at uptime >= ApplyDelaySec (default 45; the log
// is on disk before any write), logs the readback, and logs once more at ~120 s.
// Kill switch: Services\elishclk\Parameters ClkApply = 0 (log only).  Fixed levels, no governor,
// no thermal throttling (same as pipa).
#include <ntddk.h>

#define CLK_VERSION     0x0003u
#define LOG_SIZE        24576u
#define XO_KHZ          19200u
#define LUT_MAX         40u

DRIVER_INITIALIZE DriverEntry;
NTSYSAPI NTSTATUS NTAPI ZwFlushBuffersFile(HANDLE FileHandle, PIO_STATUS_BLOCK IoStatusBlock);

typedef struct {
    const CHAR *name;
    ULONG64 pa;
    PCWSTR param;
    ULONG defMhz;
    ULONG cores;                    // perf-state registers written when per-core
    volatile UCHAR *base;
    ULONG lutKhz[LUT_MAX];
    ULONG lutCnt;
} DOMAIN;

static DOMAIN g_dom[4] = {
    { "l3",     0x18590000ull, L"L3Mhz",        1612, 1 },
    { "silver", 0x18591000ull, L"CpuSilverMhz", 1804, 4 },
    { "gold",   0x18592000ull, L"CpuGoldMhz",   2419, 3 },
    { "prime",  0x18593000ull, L"CpuPrimeMhz",  2361, 1 },
};

static CHAR g_log[LOG_SIZE];
static ULONG g_logUsed;
static FAST_MUTEX g_logMutex;

static ULONG Append(CHAR *to, ULONG used, const CHAR *s)
{
    while (*s != 0 && used + 1 < LOG_SIZE) {
        to[used++] = *s++;
    }
    return used;
}

static ULONG AppendHex(CHAR *to, ULONG used, ULONG v)
{
    static const CHAR hex[] = "0123456789ABCDEF";
    CHAR b[9];
    int i;

    for (i = 7; i >= 0; i--) {
        b[i] = hex[v & 0xF];
        v >>= 4;
    }
    b[8] = 0;
    return Append(to, used, b);
}

static ULONG AppendDec(CHAR *to, ULONG used, ULONG v)
{
    CHAR b[12];
    int i = 11;

    b[i] = 0;
    do {
        b[--i] = (CHAR)('0' + v % 10);
        v /= 10;
    } while (v != 0 && i > 0);
    return Append(to, used, &b[i]);
}

static VOID Log2(const CHAR *dom, const CHAR *name, ULONG value, BOOLEAN dec)
{
    ULONG used;

    ExAcquireFastMutex(&g_logMutex);
    used = AppendHex(g_log, g_logUsed, (ULONG)(KeQueryInterruptTime() / 10000ull));
    used = Append(g_log, used, " ms  ");
    if (dom != NULL) {
        used = Append(g_log, used, dom);
        used = Append(g_log, used, " ");
    }
    used = Append(g_log, used, name);
    used = Append(g_log, used, " = ");
    used = dec ? AppendDec(g_log, used, value) : AppendHex(g_log, used, value);
    used = Append(g_log, used, "\r\n");
    g_logUsed = used;
    ExReleaseFastMutex(&g_logMutex);
}

#define Log(n, v)       Log2(NULL, n, v, FALSE)

static ULONG ParamRead(PCWSTR name, ULONG def)
{
    RTL_QUERY_REGISTRY_TABLE q[2];
    ULONG value = def;

    RtlZeroMemory(q, sizeof(q));
    q[0].Flags = RTL_QUERY_REGISTRY_DIRECT | RTL_QUERY_REGISTRY_TYPECHECK;
    q[0].Name = (PWSTR)name;
    q[0].EntryContext = &value;
    q[0].DefaultType = (REG_DWORD << RTL_QUERY_REGISTRY_TYPECHECK_SHIFT) | REG_NONE;
    if (!NT_SUCCESS(RtlQueryRegistryValues(RTL_REGISTRY_SERVICES, L"elishclk\\Parameters", q, NULL, NULL))) {
        return def;
    }
    return value;
}

static ULONG Rd(volatile UCHAR *b, ULONG o)
{
    return READ_REGISTER_ULONG((volatile ULONG *)(b + o));
}

// Read the LUT like Linux qcom_cpufreq_hw_read_lut (epss): stop at the first repeated frequency.
static VOID ReadDomain(DOMAIN *d)
{
    PHYSICAL_ADDRESS pa;
    ULONG i, prev = 0, ctrl, en;

    pa.QuadPart = (LONGLONG)d->pa;
    d->base = (volatile UCHAR *)MmMapIoSpaceEx(pa, PAGE_SIZE, PAGE_READWRITE | PAGE_NOCACHE);
    if (d->base == NULL) {
        Log2(d->name, "map failed", 0, FALSE);
        return;
    }
    en = Rd(d->base, 0x000);
    ctrl = Rd(d->base, 0x0B0);
    Log2(d->name, "enable", en, FALSE);
    Log2(d->name, "dcvs ctrl", ctrl, FALSE);
    d->lutCnt = 0;
    for (i = 0; i < LUT_MAX; i++) {
        ULONG v = Rd(d->base, 0x100 + 4 * i);
        ULONG src = v >> 30, lval = v & 0xFF;
        ULONG khz = src ? XO_KHZ * lval : 300000u;

        if (i > 0 && khz == prev) {
            break;
        }
        d->lutKhz[i] = khz;
        d->lutCnt = i + 1;
        prev = khz;
    }
    for (i = 0; i < d->lutCnt; i++) {
        Log2(d->name, "lut mhz", d->lutKhz[i] / 1000u, TRUE);
    }
    for (i = 0; i < ((ctrl & 1u) ? d->cores : 1u); i++) {
        ULONG s = Rd(d->base, 0x320 + 4 * i);

        Log2(d->name, "perf state", s, FALSE);
        if (s < d->lutCnt) {
            Log2(d->name, "  = mhz", d->lutKhz[s] / 1000u, TRUE);
        }
    }
}

static VOID ApplyDomain(DOMAIN *d)
{
    ULONG mhz = ParamRead(d->param, d->defMhz), i, idx = 0xFFFFFFFFu, ctrl;

    if (d->base == NULL || d->lutCnt == 0) {
        return;
    }
    if (mhz == 0) {
        Log2(d->name, "target 0, left alone", 0, FALSE);
        return;
    }
    for (i = 0; i < d->lutCnt; i++) {
        if (d->lutKhz[i] / 1000u <= mhz && (idx == 0xFFFFFFFFu || d->lutKhz[i] > d->lutKhz[idx])) {
            idx = i;
        }
    }
    if (idx == 0xFFFFFFFFu) {
        Log2(d->name, "no lut entry <= target mhz", mhz, TRUE);
        return;
    }
    ctrl = Rd(d->base, 0x0B0);
    Log2(d->name, "set index", idx, FALSE);
    Log2(d->name, "  mhz", d->lutKhz[idx] / 1000u, TRUE);
    for (i = 0; i < ((ctrl & 1u) ? d->cores : 1u); i++) {
        WRITE_REGISTER_ULONG((volatile ULONG *)(d->base + 0x320 + 4 * i), idx);
    }
    KeMemoryBarrier();
    for (i = 0; i < ((ctrl & 1u) ? d->cores : 1u); i++) {
        Log2(d->name, "  readback", Rd(d->base, 0x320 + 4 * i), FALSE);
    }
}

// v3 (D3, 2026-12-11): DDR bandwidth vote from the display RSC.  D2 read it (0x0AF20000): RSC v2
// (id 00020000), DRV_PRNT_CHLD_CONFIG 80000002 = 2 TCS x 16 commands for drv 0, TCSs at +0x1C00
// and +0x1EA0, both idle (STATUS 1), CMD_ENABLE 0, CONTROL 0: nobody uses them in our Windows.
// QualcommPEP owns the apps RSC, so the f525 G3 vote (apps TCS 0) moves here, same commands:
// BCM MC0 0x50000, SH0 0x50004, ACV 0x5007C from cmd-db; level 1 = Linux GPU vote (MC0 y 10690,
// SH0 y 7216, ACV 8/8; G3: membw copy 3.3 -> 8.7 GB/s), 2 = largest (0x3FFF; G3: 13 GB/s),
// 0 = released (valid 0).  One AMC request on TCS 0 (Linux uses a wake TCS as AMC when a DRV has
// no active TCS), each write committed and waited for, the TCS left fully clean afterwards.
// Services\elishclk\Parameters DdrVote (default 1), re-read every 2 s: change it with a .reg file,
// no reboot.  DdrVote = 3 disables the display-RSC path completely (never touched).
#define DRSC_TCS        0x1C00u
#define TCS_STRIDE      0x2A0u
#define TCS_IRQ_CLEAR   0x008u
#define TCS_WAIT_CMPL   0x010u
#define TCS_CONTROL     0x014u
#define TCS_STATUS      0x018u
#define TCS_CMD_ENABLE  0x01Cu
#define TCS_CMD_MSGID   0x030u
#define TCS_CMD_ADDR    0x034u
#define TCS_CMD_DATA    0x038u
#define TCS_CMD_STATUS  0x03Cu
#define TCS_CMD_STRIDE  0x014u
#define BCM_CMD(valid, x, y) ((1u << 30) | ((valid) ? (1u << 29) : 0u) | (((x) & 0x3FFFu) << 14) | ((y) & 0x3FFFu))

static volatile UCHAR *g_drsc;
static ULONG g_ddrSent = 0xFFFFFFFFu, g_ddrFails;

static VOID DW(ULONG reg, ULONG v)
{
    WRITE_REGISTER_ULONG((volatile ULONG *)(g_drsc + DRSC_TCS + reg), v);
}

static ULONG DR(ULONG reg)
{
    return READ_REGISTER_ULONG((volatile ULONG *)(g_drsc + DRSC_TCS + reg));
}

static BOOLEAN DispDdrSend(ULONG level)
{
    static const ULONG addr[3] = { 0x50000u, 0x50004u, 0x5007Cu };
    ULONG data[3], i, done = 0, polls;

    if (g_drsc == NULL) {
        PHYSICAL_ADDRESS pa;
        volatile UCHAR *cc;
        ULONG gdsc, ahb;

        pa.QuadPart = 0x0AF00000ll;
        cc = (volatile UCHAR *)MmMapIoSpaceEx(pa, 0x4000, PAGE_READWRITE | PAGE_NOCACHE);
        if (cc == NULL) {
            return FALSE;
        }
        gdsc = Rd(cc, 0x3000);
        ahb = Rd(cc, 0x100C);
        MmUnmapIoSpace((PVOID)cc, 0x4000);
        if ((gdsc & 0x80000000u) == 0 || (ahb & 0x80000000u) != 0) {
            Log("ddr: display rsc not powered/clocked, no vote", ahb);
            g_ddrFails = 99;
            return FALSE;
        }
        pa.QuadPart = 0x0AF20000ll;
        g_drsc = (volatile UCHAR *)MmMapIoSpaceEx(pa, 0x4000, PAGE_READWRITE | PAGE_NOCACHE);
        if (g_drsc == NULL || READ_REGISTER_ULONG((volatile ULONG *)g_drsc) != 0x00020000u ||
            (READ_REGISTER_ULONG((volatile ULONG *)(g_drsc + 0xC)) & 0x3Fu) < 1u) {
            Log("ddr: display rsc id/config unexpected, no vote", g_drsc ? READ_REGISTER_ULONG((volatile ULONG *)g_drsc) : 0);
            g_ddrFails = 99;
            return FALSE;
        }
    }
    if (level == 1u) {
        data[0] = BCM_CMD(1, 0, 10690);
        data[1] = BCM_CMD(1, 0, 7216);
        data[2] = BCM_CMD(1, 8, 8);
    } else if (level == 2u) {
        data[0] = BCM_CMD(1, 0x3FFF, 0x3FFF);
        data[1] = BCM_CMD(1, 0x3FFF, 0x3FFF);
        data[2] = BCM_CMD(1, 8, 8);
    } else {
        data[0] = BCM_CMD(0, 0, 0);
        data[1] = BCM_CMD(0, 0, 0);
        data[2] = BCM_CMD(0, 0, 0);
    }
    if (DR(TCS_STATUS) == 0 || DR(TCS_CMD_ENABLE) != 0) {
        Log("ddr: display tcs 0 busy, nothing sent; status", DR(TCS_STATUS));
        g_ddrFails++;
        return FALSE;
    }
    for (i = 0; i < 3; i++) {
        DW(TCS_CMD_MSGID + i * TCS_CMD_STRIDE, 8u | (1u << 8) | (1u << 16));
        DW(TCS_CMD_ADDR + i * TCS_CMD_STRIDE, addr[i]);
        DW(TCS_CMD_DATA + i * TCS_CMD_STRIDE, data[i]);
    }
    DW(TCS_WAIT_CMPL, 7);
    DW(TCS_CMD_ENABLE, 7);
    DW(TCS_CONTROL, DR(TCS_CONTROL) & ~((1u << 24) | (1u << 16)));
    DW(TCS_CONTROL, 1u << 16);
    DW(TCS_CONTROL, (1u << 16) | (1u << 24));
    for (polls = 0; polls < 1000 && done != 7; polls++) {
        for (i = 0; i < 3; i++) {
            if (DR(TCS_CMD_STATUS + i * TCS_CMD_STRIDE) & (1u << 16)) {
                done |= 1u << i;
            }
        }
        if (done != 7) {
            KeStallExecutionProcessor(10);
        }
    }
    DW(TCS_CMD_ENABLE, 0);
    DW(TCS_WAIT_CMPL, 0);
    WRITE_REGISTER_ULONG((volatile ULONG *)(g_drsc + DRSC_TCS + TCS_IRQ_CLEAR), 1u);
    DW(TCS_CONTROL, 0);
    Log("ddr: display rsc vote level", level);
    Log("  completed mask (7 = all)", done);
    Log("  polls", polls);
    if (done == 7) {
        g_ddrSent = level;
        g_ddrFails = 0;
        return TRUE;
    }
    g_ddrFails++;
    return FALSE;
}

// v2 (D2, 2026-12-11): read-only probe of the display RSC (0x0AF20000), an RPMh DRV that nothing in
// our Windows uses (no MDSS driver, QualcommPEP display CRM off): can it carry our DDR BCM votes?
// Guarded: only with the MDSS GDSC on and the RSCC AHB clock running (dispcc-sm8250: mdss gdscr
// 0x3000, rscc_ahb cbcr 0x100C, rscc_vsync cbcr 0x1008).  "about to" lines reach the disk first.
static VOID LogOff(const CHAR *what, ULONG off, ULONG v)
{
    CHAR n[48];
    ULONG u = 0;

    u = Append(n, u, what);
    u = Append(n, u, " +");
    u = AppendHex(n, u, off);
    n[u] = 0;
    Log(n, v);
}

static NTSTATUS WriteLogFile(VOID);

static VOID DispRscProbe(VOID)
{
    PHYSICAL_ADDRESS pa;
    volatile UCHAR *cc, *rsc;
    ULONG gdsc, ahb, vs, o, m, k;
    static const ULONG tcsBase[2] = { 0xD00u, 0x1C00u };
    static const ULONG tcsReg[6] = { 0x14u, 0x18u, 0x1Cu, 0x30u, 0x34u, 0x38u };

    Log("disp rsc: about to read dispcc", 0);
    (VOID)WriteLogFile();
    pa.QuadPart = 0x0AF00000ll;
    cc = (volatile UCHAR *)MmMapIoSpaceEx(pa, 0x4000, PAGE_READWRITE | PAGE_NOCACHE);
    if (cc == NULL) {
        Log("disp rsc: dispcc map failed", 0);
        return;
    }
    gdsc = Rd(cc, 0x3000);
    ahb = Rd(cc, 0x100C);
    vs = Rd(cc, 0x1008);
    MmUnmapIoSpace((PVOID)cc, 0x4000);
    Log("dispcc mdss gdscr", gdsc);
    Log("dispcc rscc ahb cbcr", ahb);
    Log("dispcc rscc vsync cbcr", vs);
    if ((gdsc & 0x80000000u) == 0 || (ahb & 0x80000000u) != 0) {
        Log("disp rsc: not powered/clocked, not read", 0);
        return;
    }
    Log("disp rsc: about to read header", 0);
    (VOID)WriteLogFile();
    pa.QuadPart = 0x0AF20000ll;
    rsc = (volatile UCHAR *)MmMapIoSpaceEx(pa, 0x4000, PAGE_READWRITE | PAGE_NOCACHE);
    if (rsc == NULL) {
        Log("disp rsc: map failed", 0);
        return;
    }
    for (o = 0; o < 0x40; o += 4) {
        LogOff("rsc", o, Rd(rsc, o));
    }
    for (k = 0; k < 2; k++) {
        Log("disp rsc: about to read tcs area", tcsBase[k]);
        (VOID)WriteLogFile();
        LogOff("rsc irq enable", tcsBase[k], Rd(rsc, tcsBase[k]));
        LogOff("rsc irq status", tcsBase[k] + 4, Rd(rsc, tcsBase[k] + 4));
        for (m = 0; m < 4; m++) {
            for (o = 0; o < 6; o++) {
                ULONG off = tcsBase[k] + m * 0x2A0u + tcsReg[o];

                LogOff("rsc tcs", off, Rd(rsc, off));
            }
        }
    }
    MmUnmapIoSpace((PVOID)rsc, 0x4000);
    Log("disp rsc: probe done", 0);
}

static NTSTATUS WriteLogFile(VOID)
{
    static const UNICODE_STRING path = RTL_CONSTANT_STRING(L"\\SystemRoot\\elish-clk.log");
    static CHAR copy[LOG_SIZE];
    OBJECT_ATTRIBUTES attributes;
    IO_STATUS_BLOCK io;
    HANDLE file;
    NTSTATUS status;
    ULONG used;

    ExAcquireFastMutex(&g_logMutex);
    used = g_logUsed;
    RtlCopyMemory(copy, g_log, used);
    ExReleaseFastMutex(&g_logMutex);
    InitializeObjectAttributes(&attributes, (PUNICODE_STRING)&path,
                               OBJ_KERNEL_HANDLE | OBJ_CASE_INSENSITIVE, NULL, NULL);
    status = ZwCreateFile(&file, GENERIC_WRITE | SYNCHRONIZE, &attributes, &io, NULL,
                          FILE_ATTRIBUTE_NORMAL, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                          FILE_OVERWRITE_IF, FILE_SYNCHRONOUS_IO_NONALERT | FILE_NON_DIRECTORY_FILE,
                          NULL, 0);
    if (!NT_SUCCESS(status)) {
        return status;
    }
    status = ZwWriteFile(file, NULL, NULL, NULL, &io, copy, used, NULL, NULL);
    if (NT_SUCCESS(status)) {
        (VOID)ZwFlushBuffersFile(file, &io);
    }
    ZwClose(file);
    return status;
}

static VOID LogThread(PVOID context)
{
    LARGE_INTEGER second;
    ULONG t, i, delay = ParamRead(L"ApplyDelaySec", 45);
    BOOLEAN written = FALSE, applied = FALSE, late = FALSE, probed = FALSE;
    BOOLEAN apply = ParamRead(L"ClkCpu", 0) != 0;     // v2: CPU clocks only on request (UEFI leaves them at max)

    UNREFERENCED_PARAMETER(context);
    second.QuadPart = -10000000ll;
    for (t = 0; t < 0x7FFFFFFFu; t++) {     // v3: runs for the whole session (DdrVote watch)
        ULONG up = (ULONG)(KeQueryInterruptTime() / 10000000ull);
        BOOLEAN dirty = FALSE;

        if (written && !applied && up >= delay) {
            applied = TRUE;
            if (apply) {
                Log("apply at uptime s", up);
                for (i = 0; i < 4; i++) {
                    ApplyDomain(&g_dom[i]);
                }
            } else {
                Log("ClkCpu = 0: CPU clocks left as UEFI set them", 0);
            }
            dirty = TRUE;
        }
        if (applied && !late && up >= delay + 75) {
            late = TRUE;
            Log("recheck at uptime s", up);
            for (i = 0; i < 4; i++) {
                if (g_dom[i].base != NULL) {
                    ULONG ctrl = Rd(g_dom[i].base, 0x0B0), k;

                    for (k = 0; k < ((ctrl & 1u) ? g_dom[i].cores : 1u); k++) {
                        Log2(g_dom[i].name, "perf state", Rd(g_dom[i].base, 0x320 + 4 * k), FALSE);
                    }
                }
            }
            dirty = TRUE;
        }
        if (written && !probed) {
            probed = TRUE;
            if (ParamRead(L"DispRscProbe", 0) != 0) {
                DispRscProbe();
            }
            dirty = TRUE;
        }
        if (written && (t % 2u) == 0) {
            ULONG want = ParamRead(L"DdrVote", 1);

            if (want <= 2u && want != g_ddrSent && g_ddrFails < 5) {
                (VOID)DispDdrSend(want);
                dirty = TRUE;
            }
        }
        if (!written || dirty) {
            if (NT_SUCCESS(WriteLogFile())) {
                written = TRUE;
            }
        }

        KeDelayExecutionThread(KernelMode, FALSE, &second);
    }
    PsTerminateSystemThread(STATUS_SUCCESS);
}

NTSTATUS DriverEntry(PDRIVER_OBJECT DriverObject, PUNICODE_STRING RegistryPath)
{
    HANDLE thread;
    ULONG i;

    UNREFERENCED_PARAMETER(DriverObject);
    UNREFERENCED_PARAMETER(RegistryPath);
    ExInitializeFastMutex(&g_logMutex);
    Log("elishclk version", CLK_VERSION);
    Log("ClkCpu", ParamRead(L"ClkCpu", 0));
    Log("ApplyDelaySec", ParamRead(L"ApplyDelaySec", 45));
    for (i = 0; i < 4; i++) {
        ReadDomain(&g_dom[i]);
    }
    if (NT_SUCCESS(PsCreateSystemThread(&thread, THREAD_ALL_ACCESS, NULL, NULL, NULL, LogThread, NULL))) {
        ZwClose(thread);
    }
    return STATUS_SUCCESS;     // stays loaded: the thread and the mappings live on
}
