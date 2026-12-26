import 'package:equatable/equatable.dart';

enum Screen { library, find, reading, search, settings }

class NavigationState extends Equatable {
  final Screen currentScreen;
  final bool isLibraryEmpty;
  final bool hasCheckedLibrary;

  /// האפליקציה עלתה בלי כרטיסיות שמורות: מסך העיון הריק הוא הבית, ואין
  /// כרטיסיה להמתין לה לפני חשיפת החלון.
  final bool startsEmpty;

  const NavigationState({
    required this.currentScreen,
    this.isLibraryEmpty = false,
    this.hasCheckedLibrary = false,
    this.startsEmpty = false,
  });

  factory NavigationState.initial(bool hasTabs) {
    return NavigationState(
      currentScreen: Screen.reading,
      startsEmpty: !hasTabs,
      isLibraryEmpty: false,
    );
  }

  NavigationState copyWith({
    Screen? currentScreen,
    bool? isLibraryEmpty,
    bool? hasCheckedLibrary,
  }) {
    return NavigationState(
      currentScreen: currentScreen ?? this.currentScreen,
      isLibraryEmpty: isLibraryEmpty ?? this.isLibraryEmpty,
      hasCheckedLibrary: hasCheckedLibrary ?? this.hasCheckedLibrary,
      startsEmpty: startsEmpty,
    );
  }

  @override
  List<Object?> get props => [
    currentScreen,
    isLibraryEmpty,
    hasCheckedLibrary,
    startsEmpty,
  ];
}
