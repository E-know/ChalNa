import ProjectDescription
import ProjectDescriptionHelpers

let project = Project(
    name: "ChalNa",
    targets: [
        Module.framework(
            name: "DesignSystem",
            isDynamic: true
        ),
        Module.framework(
            name: "FileStorage"
        ),
        Module.framework(name: "Models"),
        Module.framework(
            name: "CompositionService",
            dependencies: [
                .target(name: "Models"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.framework(
            name: "PhotosService",
            hasResources: true,
            dependencies: [
                .target(name: "Models"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.framework(
            name: "AnalyticsService",
            dependencies: [
                .external(name: "ComposableArchitecture"),
                .external(name: "FirebaseAnalytics"),
            ]
        ),
        Module.framework(
            name: "AppCore",
            dependencies: [
                .target(name: "Models"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.framework(
            name: "FilmLibrary",
            dependencies: [
                .target(name: "AppCore"),
                .target(name: "FileStorage"),
                .target(name: "Models"),
            ]
        ),
        Module.framework(
            name: "HomeFeature",
            dependencies: [
                .target(name: "FilmStillFeature"),
                .target(name: "AppCore"),
                .target(name: "AnalyticsService"),
                .target(name: "Models"),
                .target(name: "DesignSystem"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.framework(
            name: "MediaPickerFeature",
            dependencies: [
                .target(name: "AppCore"),
                .target(name: "AnalyticsService"),
                .target(name: "Models"),
                .target(name: "DesignSystem"),
                .target(name: "PhotosService"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.framework(
            name: "FilmStillFeature",
            dependencies: [
                .target(name: "DesignSystem"),
                .target(name: "Models"),
                .target(name: "AppCore"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.framework(
            name: "ExportFeature",
            dependencies: [
                .target(name: "FilmStillFeature"),
                .target(name: "AppCore"),
                .target(name: "AnalyticsService"),
                .target(name: "Models"),
                .target(name: "DesignSystem"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.framework(
            name: "TimelineFeature",
            dependencies: [
                .target(name: "AppCore"),
                .target(name: "Models"),
                .target(name: "DesignSystem"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.framework(
            name: "SettingsFeature",
            dependencies: [
                .target(name: "AppCore"),
                .target(name: "AnalyticsService"),
                .target(name: "Models"),
                .target(name: "DesignSystem"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.framework(
            name: "FilmDetailFeature",
            dependencies: [
                .target(name: "FilmStillFeature"),
                .target(name: "AppCore"),
                .target(name: "AnalyticsService"),
                .target(name: "Models"),
                .target(name: "DesignSystem"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        .target(
            name: "ChalNa",
            destinations: [.iPhone],
            product: .app,
            bundleId: Module.bundleIdPrefix,
            deploymentTargets: Module.deploymentTargets,
            infoPlist: .extendingDefault(
                with: [
                    "CFBundleShortVersionString": "$(MARKETING_VERSION)",
                    "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
                    "TelegramFeedbackBotToken": "$(TELEGRAM_FEEDBACK_BOT_TOKEN)",
                    "TelegramFeedbackChatID": "$(TELEGRAM_FEEDBACK_CHAT_ID)",
                    // 수출 규정 준수: 표준 HTTPS(TLS) 외 독자 암호화를 쓰지 않으므로 면제 대상.
                    // 이 키가 있으면 App Store Connect 제출 시 암호화 질문을 매번 묻지 않는다.
                    "ITSAppUsesNonExemptEncryption": false,
                    "UILaunchScreen": [
                        "UIColorName": "",
                        "UIImageName": "",
                    ],
                    "NSPhotoLibraryUsageDescription": "사진 보관함에서 편집할 Live Photo와 동영상을 불러오고, 완성한 필름을 재생합니다.",
                    "NSPhotoLibraryAddUsageDescription": "완성한 필름과 인화한 사진을 사진 앱에 저장합니다.",
                    "UIUserInterfaceStyle": "Light",
                    "UISupportedInterfaceOrientations": [
                        "UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight",
                    ],
                    "CFBundleDevelopmentRegion": "ko",
                    "CFBundleLocalizations": ["ko", "en", "ja"],
                ]
            ),
            buildableFolders: [
                "ChalNa/Sources",
                "ChalNa/Resources",
                "Modules/PhotosService/Resources",
            ],
            dependencies: [
                .target(name: "DesignSystem"),
                .target(name: "FilmLibrary"),
                .target(name: "Models"),
                .target(name: "CompositionService"),
                .target(name: "PhotosService"),
                .target(name: "AppCore"),
                .target(name: "AnalyticsService"),
                .target(name: "HomeFeature"),
                .target(name: "MediaPickerFeature"),
                .target(name: "ExportFeature"),
                .target(name: "TimelineFeature"),
                .target(name: "FilmDetailFeature"),
                .target(name: "FilmStillFeature"),
                .target(name: "SettingsFeature"),
                .external(name: "ComposableArchitecture"),
                .external(name: "FirebaseAnalytics"),
            ],
            // Firebase(GoogleUtilities 등) 가 staticFramework 로 통합되어 있어
            // ObjC 카테고리 메서드(`gul_dataByGzippingData:` 등) 가 링커의 dead-code-stripping
            // 으로 빠지면서 런타임에 unrecognized selector 가 발생. `-ObjC` 로 강제 로드.
            settings: .settings(base: [
                "CODE_SIGN_STYLE": "Automatic",
                "MARKETING_VERSION": "1.4.1",
                "CURRENT_PROJECT_VERSION": "39",
                "DEVELOPMENT_TEAM": "P2UJWPTGRX",
                "OTHER_LDFLAGS": "$(inherited) -ObjC",
            ], configurations: [
                .debug(name: "Debug", xcconfig: "Tuist/Config/TelegramFeedback.xcconfig"),
                .release(name: "Release", xcconfig: "Tuist/Config/TelegramFeedback.xcconfig"),
            ])
        ),
        // StoreKit 로컬 상점은 앱 호스트가 필요하다. 모의 상품은 이 테스트 번들 안에서만 사용한다.
        .target(
            name: "ChalNaStudioTests",
            destinations: [.iPhone],
            product: .unitTests,
            bundleId: "\(Module.bundleIdPrefix).StudioTests",
            deploymentTargets: Module.deploymentTargets,
            buildableFolders: ["ChalNa/StudioTests"],
            dependencies: [.target(name: "ChalNa"), .target(name: "AppCore")]
        ),
        // 크롭 조정 플로우 시각 검증용 UI 테스트 (devMock, XCTest — CLAUDE.md 예외 허용 대상).
        .target(
            name: "ChalNaUITests",
            destinations: [.iPhone],
            product: .uiTests,
            bundleId: "\(Module.bundleIdPrefix).UITests",
            deploymentTargets: Module.deploymentTargets,
            buildableFolders: ["ChalNa/UITests"],
            dependencies: [.target(name: "ChalNa")]
        ),
        Module.unitTests(
            for: "AppCore",
            dependencies: [
                .target(name: "Models"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.unitTests(
            for: "ExportFeature",
            dependencies: [
                .target(name: "FilmLibrary"),
                .target(name: "AppCore"),
                .target(name: "Models"),
                .target(name: "CompositionService"),
                .target(name: "PhotosService"),
                .external(name: "ComposableArchitecture"),
            ],
            additionalBuildableFolders: [
                .folder(.relativeToManifest("Modules/PhotosService/Resources")),
            ]
        ),
        Module.unitTests(
            for: "CompositionService",
            dependencies: [.target(name: "Models")]
        ),
        Module.unitTests(
            for: "PhotosService",
            dependencies: [
                .target(name: "CompositionService"),
                .target(name: "Models"),
            ],
            additionalBuildableFolders: [
                .folder(.relativeToManifest("Modules/PhotosService/Resources")),
            ]
        ),
        Module.unitTests(
            for: "TimelineFeature",
            dependencies: [
                .target(name: "AppCore"),
                .target(name: "Models"),
                .target(name: "CompositionService"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.unitTests(
            for: "MediaPickerFeature",
            dependencies: [
                .target(name: "PhotosService"),
            ]
        ),
        Module.unitTests(
            for: "SettingsFeature",
            dependencies: [
                .target(name: "AppCore"),
                .target(name: "Models"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.unitTests(
            for: "FilmStillFeature",
            dependencies: [
                .target(name: "Models"),
                .target(name: "AppCore"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.unitTests(
            for: "FilmDetailFeature",
            dependencies: [
                .target(name: "AppCore"),
                .target(name: "AnalyticsService"),
                .target(name: "Models"),
                .external(name: "ComposableArchitecture"),
            ]
        ),
        Module.unitTests(for: "DesignSystem"),
    ],
    schemes: [
        // 일반 앱 실행과 분리한다. 로컬 상품은 구입 테스트와 이 스킴의 Debug 실행 전용이다.
        .scheme(
            name: "ChalNa Studio",
            shared: true,
            buildAction: .buildAction(targets: ["ChalNa"]),
            testAction: .targets(["ChalNaStudioTests"], arguments: .arguments(environmentVariables: [
                "CHALNA_STUDIO_LOCAL": "1",
            ])),
            runAction: .runAction(
                configuration: .debug,
                executable: "ChalNa",
                arguments: .arguments(environmentVariables: ["CHALNA_STUDIO_LOCAL": "1"]),
                options: .options(storeKitConfigurationPath: "ChalNa/StudioTests/StudioTest.storekit")
            )
        ),
        .scheme(
            name: "ChalNa Dev",
            shared: true,
            buildAction: .buildAction(targets: ["ChalNa"]),
            runAction: .runAction(
                configuration: .debug,
                executable: "ChalNa",
                arguments: .arguments(environmentVariables: [
                    "CHALNA_APP_MODE": "devMock",
                ])
            )
        ),
    ]
)
