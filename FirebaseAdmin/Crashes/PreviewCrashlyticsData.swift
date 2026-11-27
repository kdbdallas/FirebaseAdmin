#if DEBUG
import Foundation

/// Sanitized live Crashlytics responses for `-PreviewData`; compiled into Debug builds only.
enum PreviewCrashlyticsData {
    static let topIssues = #"""
{
  "groups": [
    {
      "metrics": [
        {
          "startTime": "2026-11-20T00:00:00Z",
          "endTime": "2026-11-27T23:59:59Z",
          "eventsCount": "1",
          "impactedUsersCount": "1",
          "sessionsCount": "1",
          "impactedSessionsCount": "1",
          "totalUsersCount": "2",
          "totalSessionsCount": "12",
          "crashFreeUsersPercentage": 50,
          "crashFreeSessionsPercentage": 91.66667
        }
      ],
      "issue": {
        "id": "0000000000000000000000000000a001",
        "title": "[Demo] SettingsView.swift - closure #1 in closure #1 in SettingsView.body.getter",
        "subtitle": "EXC_BREAKPOINT",
        "errorType": "FATAL",
        "sampleEvent": "projects/123/apps/1:123:ios:abc123def456/events/00000000000000000000000000000001_1",
        "uri": "https://console.firebase.google.com/v1/appid/project/demo-project/crashlytics/app/1:123:ios:abc123def456/issues/0000000000000000000000000000a001?&time=1795132800000:1795823999000",
        "firstSeenVersion": "1.0",
        "lastSeenVersion": "1.0",
        "signals": [
          {
            "signal": "SIGNAL_FRESH",
            "description": "This issue first appeared today."
          }
        ],
        "state": "OPEN",
        "name": "projects/123/apps/1:123:ios:abc123def456/issues/0000000000000000000000000000a001"
      }
    }
  ],
  "name": "projects/123/apps/1:123:ios:abc123def456/reports/topIssues",
  "displayName": "Top Issues",
  "usage": "Returns aggregate metrics, grouped by issue. Issue groups are sorted by event count, in descending order. For mobile apps, totalUsersCount and totalSessionsCount represent the total distinct active users and sessions across the entire app for the filtered interval, rather than per issue. These totals are computed only from Crashlytics SDKs that support crash-free metrics (excluding Google Analytics), and are only populated for issues with events that occurred in sessions starting within the interval. For web apps, crashFreeUsersPercentage and crashFreeSessionsPercentage are not populated."
}
"""#

    static let topVersions = #"""
{
  "groups": [
    {
      "metrics": [
        {
          "startTime": "2026-11-20T16:11:41Z",
          "endTime": "2026-11-27T16:11:41Z",
          "eventsCount": "1",
          "impactedUsersCount": "1",
          "sessionsCount": "1",
          "impactedSessionsCount": "1",
          "totalUsersCount": "1",
          "totalSessionsCount": "6",
          "crashFreeSessionsPercentage": 83.33333
        }
      ],
      "version": {
        "displayVersion": "1.0",
        "buildVersion": "42",
        "displayName": "1.0 (42)"
      }
    }
  ],
  "name": "projects/123/apps/1:123:ios:abc123def456/reports/topVersions",
  "displayName": "Top Versions",
  "usage": "Returns aggregate metrics, grouped by app version. Versions are sorted by event count, in descending order. For mobile apps, totalUsersCount and totalSessionsCount represent the total distinct active users and sessions for each app version, computed from Crashlytics SDKs that support crash-free metrics. For web apps, filtering by custom keys via filterExpression is supported, and crashFreeUsersPercentage and crashFreeSessionsPercentage are not populated."
}
"""#

    static let topOperatingSystems = #"""
{
  "groups": [
    {
      "metrics": [
        {
          "startTime": "2026-11-20T16:11:41Z",
          "endTime": "2026-11-27T16:11:41Z",
          "eventsCount": "1",
          "impactedUsersCount": "1",
          "sessionsCount": "1",
          "impactedSessionsCount": "1",
          "totalUsersCount": "2",
          "totalSessionsCount": "12",
          "crashFreeUsersPercentage": 50,
          "crashFreeSessionsPercentage": 91.66667
        }
      ],
      "operatingSystem": {
        "displayVersion": "26.6.2",
        "os": "macOS",
        "displayName": "macOS (26.6.2)"
      }
    }
  ],
  "name": "projects/123/apps/1:123:ios:abc123def456/reports/topOperatingSystems",
  "displayName": "Top Operating Systems",
  "usage": "Returns aggregate metrics, grouped by device operating systems and their versions. Operating systems are sorted by event count, in descending order. For mobile apps, totalUsersCount and totalSessionsCount represent the total distinct active users and sessions for each operating system version, computed from Crashlytics SDKs that support crash-free metrics. For web apps, filtering by custom keys via filterExpression is supported, and crashFreeUsersPercentage and crashFreeSessionsPercentage are not populated."
}
"""#

    static let topDevices = #"""
{
  "groups": [
    {
      "metrics": [
        {
          "startTime": "2026-11-20T16:11:41Z",
          "endTime": "2026-11-27T16:11:41Z",
          "eventsCount": "1",
          "impactedUsersCount": "1",
          "sessionsCount": "1",
          "impactedSessionsCount": "1",
          "totalUsersCount": "2",
          "totalSessionsCount": "12",
          "crashFreeUsersPercentage": 50,
          "crashFreeSessionsPercentage": 91.66667
        }
      ],
      "subgroups": [
        {
          "metrics": [
            {
              "startTime": "2026-11-20T16:11:41Z",
              "endTime": "2026-11-27T16:11:41Z",
              "eventsCount": "1",
              "impactedUsersCount": "1",
              "sessionsCount": "1",
              "impactedSessionsCount": "1",
              "totalUsersCount": "2",
              "totalSessionsCount": "12",
              "crashFreeUsersPercentage": 50,
              "crashFreeSessionsPercentage": 91.66667
            }
          ],
          "device": {
            "manufacturer": "Apple",
            "model": "Mac14,2",
            "displayName": "Apple (Mac14,2)",
            "marketingName": "MacBook Air (M2, 2022)",
            "companyName": "Apple"
          }
        }
      ],
      "operatingSystem": {
        "deviceType": "CATEGORY_DESKTOP"
      }
    }
  ],
  "name": "projects/123/apps/1:123:ios:abc123def456/reports/topAppleDevices",
  "displayName": "Top Apple Devices",
  "usage": "Returns aggregate metrics, grouped by operating system and Apple device. Devices are sorted by event count, in descending order. totalUsersCount and totalSessionsCount represent the total distinct active users and sessions for each device, computed from Crashlytics SDKs that support crash-free metrics."
}
"""#

    static let issue = #"""
{
  "id": "0000000000000000000000000000a001",
  "title": "[Demo] SettingsView.swift - closure #1 in closure #1 in SettingsView.body.getter",
  "subtitle": "EXC_BREAKPOINT",
  "errorType": "FATAL",
  "sampleEvent": "projects/123/apps/1:123:ios:abc123def456/events/00000000000000000000000000000001_1",
  "uri": "https://console.firebase.google.com/v1/appid/project/demo-project/crashlytics/app/1:123:ios:abc123def456/issues/0000000000000000000000000000a001?&time=90d",
  "firstSeenVersion": "1.0",
  "lastSeenVersion": "1.0",
  "signals": [
    {
      "signal": "SIGNAL_FRESH",
      "description": "This issue first appeared today."
    }
  ],
  "state": "OPEN",
  "name": "projects/123/apps/1:123:ios:abc123def456/issues/0000000000000000000000000000a001",
  "variants": [
    {
      "id": "0000000000000000000000000000b001",
      "sampleEvent": "projects/123/apps/1:123:ios:abc123def456/events/00000000000000000000000000000001_1",
      "uri": "https://console.firebase.google.com/v1/appid/project/demo-project/crashlytics/app/1:123:ios:abc123def456/issues/0000000000000000000000000000a001?&time=90d&subIssues=0000000000000000000000000000b001"
    }
  ]
}
"""#

    static let events = #"""
{
  "events": [
    {
      "name": "projects/123/apps/1:123:ios:abc123def456/events/00000000000000000000000000000001_1",
      "platform": "MAC_OS_X",
      "bundleOrPackage": "com.example.Demo",
      "eventId": "1",
      "eventTime": "2026-11-27T15:54:59Z",
      "receivedTime": "2026-11-27T15:55:15Z",
      "issue": {
        "id": "0000000000000000000000000000a001",
        "title": "[Demo] SettingsView.swift - closure #1 in closure #1 in SettingsView.body.getter",
        "subtitle": "EXC_BREAKPOINT",
        "errorType": "FATAL",
        "sampleEvent": "projects/123/apps/1:123:ios:abc123def456/events/00000000000000000000000000000001_1"
      },
      "device": {
        "manufacturer": "Apple",
        "model": "Mac14,2",
        "architecture": "ARM64",
        "displayName": "Apple (Mac14,2)",
        "marketingName": "MacBook Air (M2, 2022)",
        "companyName": "Apple",
        "formFactor": "DESKTOP"
      },
      "memory": {
        "used": "6000000000",
        "free": "2000000000"
      },
      "storage": {},
      "operatingSystem": {
        "displayVersion": "26.6.2",
        "os": "MACOS",
        "modificationState": "UNMODIFIED",
        "type": "MACOS",
        "deviceType": "DESKTOP",
        "displayName": "macOS (26.6.2)"
      },
      "version": {
        "displayVersion": "1.0",
        "buildVersion": "42",
        "displayName": "1.0 (42)"
      },
      "customKeys": {
        "crash_info_entry_0": "Demo/SettingsView.swift:17: Fatal error: Crash was triggered"
      },
      "installationUuid": "00000000000000000000000000000000000000000000000000000000DEADBEEF",
      "crashlyticsSdkVersion": "13.2.0",
      "appOrientation": "UNKNOWN_ORIENTATION",
      "deviceOrientation": "UNKNOWN_ORIENTATION",
      "blameFrame": {
        "line": "17",
        "file": "SettingsView.swift",
        "symbol": "closure #1 in closure #1 in SettingsView.body.getter",
        "offset": "17",
        "address": "1190148",
        "library": "Demo",
        "owner": "DEVELOPER",
        "blamed": true
      },
      "threads": [
        {
          "crashed": true,
          "queue": "com.apple.main-thread",
          "signal": "EXC_BREAKPOINT",
          "crashAddress": "6918900996",
          "title": "Crashed: com.apple.main-thread",
          "subtitle": "EXC_BREAKPOINT  0x000000019c660d04",
          "blamed": true,
          "frames": [
            {
              "symbol": "$ss17_assertionFailure__4file4line5flagss5NeverOs12StaticStringV_SSAHSus6UInt32VtF",
              "offset": "172",
              "address": "1449220",
              "library": "libswiftCore.dylib",
              "owner": "PLATFORM"
            },
            {
              "line": "17",
              "file": "SettingsView.swift",
              "symbol": "closure #1 in closure #1 in SettingsView.body.getter",
              "offset": "17",
              "address": "1190148",
              "library": "Demo",
              "owner": "DEVELOPER",
              "blamed": true
            },
            {
              "symbol": "$s7SwiftUI12ButtonActionO14callAsFunctionyyFyyScMYcXEfU_TA",
              "offset": "32",
              "address": "20068824",
              "library": "SwiftUI",
              "owner": "PLATFORM"
            },
            {
              "symbol": "$sScM14assumeIsolated_4file4linexxyKScMYcXE_s12StaticStringVSutKs8SendableRzlFZyt_Tg5",
              "offset": "140",
              "address": "20341796",
              "library": "SwiftUI",
              "owner": "PLATFORM"
            },
            {
              "symbol": "$s7SwiftUI12ButtonActionO14callAsFunctionyyF",
              "offset": "592",
              "address": "20053224",
              "library": "SwiftUI",
              "owner": "PLATFORM"
            },
            {
              "symbol": "$s7SwiftUI27PlatformItemListButtonStyleV8makeBody13configurationQrAA09PrimitivefG13ConfigurationV_tFyycAGYbcfu_yycfu0_TATm",
              "offset": "88",
              "address": "1536716",
              "library": "SwiftUI",
              "owner": "PLATFORM"
            },
            {
              "symbol": "$s7SwiftUI14ButtonBehaviorV5ended33_AEEDD090E917AC57C12008D974DC6805LLyyF",
              "offset": "252",
              "address": "10007056",
              "library": "SwiftUI",
              "owner": "PLATFORM"
            },
            {
              "symbol": "$s7SwiftUI14ButtonBehaviorV4bodyQrvgyyYbcACyxGYbcfu_yyYbcfu0_TA",
              "offset": "36",
              "address": "10039552",
              "library": "SwiftUI",
              "owner": "PLATFORM"
            },
            {
              "symbol": "$s7SwiftUI14_ButtonGestureV12internalBodyQrvgAA04_MapD0VyAA09PrimitivecD0VytGyXEfU_ySo7CGPointVSgcfU0_yyScMYcXEfU_TA",
              "offset": "36",
              "address": "19563168",
              "library": "SwiftUI",
              "owner": "PLATFORM"
            },
            {
              "symbol": "$sScM14assumeIsolated_4file4linexxyKScMYcXE_s12StaticStringVSutKs8SendableRzlFZyt_Tg5",
              "offset": "140",
              "address": "20341796",
              "library": "SwiftUI",
              "owner": "PLATFORM"
            }
          ]
        },
        {
          "name": "com.apple.NSEventThread",
          "title": "com.apple.NSEventThread",
          "frames": [
            {
              "symbol": "mach_msg2_trap",
              "offset": "8",
              "address": "3124",
              "library": "libsystem_kernel.dylib",
              "owner": "SYSTEM"
            },
            {
              "symbol": "mach_msg2_internal",
              "offset": "76",
              "address": "79268",
              "library": "libsystem_kernel.dylib",
              "owner": "SYSTEM"
            },
            {
              "symbol": "mach_msg_overwrite",
              "offset": "480",
              "address": "39360",
              "library": "libsystem_kernel.dylib",
              "owner": "SYSTEM"
            },
            {
              "symbol": "mach_msg",
              "offset": "24",
              "address": "4032",
              "library": "libsystem_kernel.dylib",
              "owner": "SYSTEM"
            },
            {
              "symbol": "__CFRunLoopServiceMachPort",
              "offset": "160",
              "address": "516360",
              "library": "CoreFoundation",
              "owner": "PLATFORM"
            },
            {
              "symbol": "__CFRunLoopRun",
              "offset": "1188",
              "address": "510452",
              "library": "CoreFoundation",
              "owner": "PLATFORM"
            },
            {
              "symbol": "_CFRunLoopRunSpecificWithOptions",
              "offset": "532",
              "address": "1372772",
              "library": "CoreFoundation",
              "owner": "PLATFORM"
            },
            {
              "symbol": "_NSEventThread",
              "offset": "184",
              "address": "1420460",
              "library": "AppKit",
              "owner": "PLATFORM"
            },
            {
              "symbol": "_pthread_start",
              "offset": "136",
              "address": "27736",
              "library": "libsystem_pthread.dylib",
              "owner": "SYSTEM"
            },
            {
              "symbol": "thread_start",
              "offset": "8",
              "address": "7196",
              "library": "libsystem_pthread.dylib",
              "owner": "SYSTEM"
            }
          ]
        },
        {
          "name": "com.google.firebase.crashlytics.MachExceptionServer",
          "title": "com.google.firebase.crashlytics.MachExceptionServer",
          "frames": [
            {
              "line": "392",
              "file": "FIRCLSProcess.c",
              "symbol": "FIRCLSProcessRecordAllThreads",
              "offset": "392",
              "address": "4078704",
              "library": "Demo",
              "owner": "THIRD_PARTY"
            },
            {
              "line": "423",
              "file": "FIRCLSProcess.c",
              "symbol": "FIRCLSProcessRecordAllThreads",
              "offset": "423",
              "address": "4079732",
              "library": "Demo",
              "owner": "THIRD_PARTY"
            },
            {
              "line": "39",
              "file": "FIRCLSHandler.m",
              "symbol": "FIRCLSHandler",
              "offset": "39",
              "address": "4134380",
              "library": "Demo",
              "owner": "THIRD_PARTY"
            },
            {
              "line": "571",
              "file": "FIRCLSMachException.c",
              "symbol": "FIRCLSMachExceptionServer",
              "offset": "571",
              "address": "4137624",
              "library": "Demo",
              "owner": "THIRD_PARTY"
            },
            {
              "symbol": "_pthread_start",
              "offset": "136",
              "address": "27736",
              "library": "libsystem_pthread.dylib",
              "owner": "SYSTEM"
            },
            {
              "symbol": "thread_start",
              "offset": "8",
              "address": "7196",
              "library": "libsystem_pthread.dylib",
              "owner": "SYSTEM"
            }
          ]
        }
      ],
      "processState": "FOREGROUND",
      "issueVariant": {
        "id": "0000000000000000000000000000b001"
      },
      "crashlyticsSessionId": "00000000000000000000000000000001"
    }
  ]
}
"""#
    static func body(_ name: String) -> String {
        switch name {
        case "topIssues": topIssues
        case "topVersions": topVersions
        case "topOperatingSystems": topOperatingSystems
        case "issue": issue
        case "events": events
        default: topDevices
        }
    }
}
#endif
