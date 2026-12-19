# Xcode Cloud와 TestFlight 내부 배포 확인

1. 앱 코드에 영향을 주지 않는 변경으로 `develop` 대상 PR을 연다.
2. Xcode Cloud의 TestFlight 워크플로가 수동 실행 없이 시작되는지 확인한다. 빌드의 PR 번호와 소스 커밋을 GitHub와 대조한다.
3. iOS 아카이브가 성공하면 해당 실행에 연결된 TestFlight 빌드 번호를 확인한다.
4. 같은 빌드가 처리를 마치고 내부 테스트 그룹에서 테스트 가능한지 확인한다.
