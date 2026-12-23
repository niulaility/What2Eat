/// Malaysian banks a vendor can be paid out to. The code is Xendit's payout
/// channel code (GET /payouts_channels?currency=MYR), which Xendit routes the
/// transfer by.
typedef VendorPayoutBank = ({String name, String code});

const vendorPayoutBanks = <VendorPayoutBank>[
  (name: 'AEON Bank', code: 'MY_AEON'),
  (name: 'Affin Bank', code: 'MY_AFFIN'),
  (name: 'Agrobank', code: 'MY_AGRO'),
  (name: 'Al Rajhi Bank', code: 'MY_RAJHI'),
  (name: 'Alliance Bank', code: 'MY_ALLIANCE'),
  (name: 'Ambank', code: 'MY_AMBANK'),
  (name: 'Bank Islam', code: 'MY_ISLAM'),
  (name: 'Bank Muamalat', code: 'MY_MUAMALAT'),
  (name: 'Bank of America', code: 'MY_BOA'),
  (name: 'Bank of China', code: 'MY_BOC'),
  (name: 'Bank Rakyat', code: 'MY_RAKYAT'),
  (name: 'Bank Simpanan Nasional', code: 'MY_BSN'),
  (name: 'BNP Paribas', code: 'MY_BNP'),
  (name: 'Boost Bank Berhad', code: 'MY_BOOST_BANK'),
  (name: 'China Construction Bank', code: 'MY_CCB'),
  (name: 'CIMB Bank', code: 'MY_CIMB'),
  (name: 'Citibank', code: 'MY_CITI'),
  (name: 'Deutsche Bank', code: 'MY_DEUTSCHE'),
  (name: 'GX Bank Berhad', code: 'MY_GXB'),
  (name: 'Hong Leong Bank', code: 'MY_HLB'),
  (name: 'HSBC Bank', code: 'MY_HSBC'),
  (name: 'Industrial & Commercial Bank of China', code: 'MY_ICBC'),
  (name: 'JP Morgan Chase', code: 'MY_JPM'),
  (name: 'KAF Digital Bank', code: 'MY_KAF'),
  (name: 'Kuwait Finance House', code: 'MY_KFH'),
  (name: 'Maybank', code: 'MY_MAYBANK'),
  (name: 'MBSB Bank Berhad', code: 'MY_MBSB'),
  (name: 'Mizuho Bank', code: 'MY_MIZUHO'),
  (name: 'MUFG bank', code: 'MY_MUFG'),
  (name: 'OCBC Bank', code: 'MY_OCBC'),
  (name: 'Public Bank', code: 'MY_PUBLIC'),
  (name: 'RHB Bank', code: 'MY_RHB'),
  (name: 'Ryt Bank', code: 'MY_RYT'),
  (name: 'Standard Chartered Bank', code: 'MY_SCB'),
  (name: 'Sumitomo Mitsui Banking Corporation', code: 'MY_SMBC'),
  (name: 'UOB Bank', code: 'MY_UOB'),
];

VendorPayoutBank? vendorPayoutBank(String code) {
  for (final bank in vendorPayoutBanks) {
    if (bank.code == code) return bank;
  }
  return null;
}

/// How the account holder is paid: as a person or as a registered business.
enum VendorAccountType {
  individual('Personal account'),
  business('Business account');

  const VendorAccountType(this.label);
  final String label;

  static VendorAccountType fromDb(String? value) =>
      value == 'business' ? business : individual;
}
