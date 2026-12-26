// SPDX-License-Identifier: GPL-3.0-or-later
// The names that saved_data_place.cpp imports from the console's library for saved data, because ps5-payload-sdk has no stub for it.
// ../build.sh makes a library of it that is only used for linking. A name that the console does not have gets the address 0.
#define NAME(name) \
  void name(void); \
  void name(void) {}
NAME(sceSaveDataInitialize3)
NAME(sceSaveDataCreateTransactionResource)
NAME(sceSaveDataDeleteTransactionResource)
NAME(sceSaveDataMount3)
NAME(sceSaveDataPrepare)
NAME(sceSaveDataSetParam)
NAME(sceSaveDataCommit)
NAME(sceSaveDataUmount2)
NAME(sceSaveDataDelete)
