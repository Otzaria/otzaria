type
  // WIN32_FIND_DATAW: ‏44 בתים לפני השם, 592 בתים בסך הכול.
  TPdfFindData = record
    Attributes: LongWord;
    Metadata: array[0..9] of LongWord;
    FileName: array[0..259] of Word;
    AlternateName: array[0..13] of Word;
  end;
