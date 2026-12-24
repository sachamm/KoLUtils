import <smmUtils.ash>
// An abort ends the script, but finally blocks still run. So this check has its
// own script: the outer finally reads the limit after the capped retrieval aborts.
string limitDuring;
boolean abortingRetrieval(int quantity,item it) {
 limitDuring=smmRecoveryProperty("autoBuyPriceLimit");
 abort("expected fixture abort");
 return true;
}
void main() {
 smmRecoveryPolicyTestMode=true;
 smmRecoveryTestProperties["autoBuyPriceLimit"]="20000"; smmRecoveryTestProperties["buyScript"]="fixture-buy";
 smmAcquisitionRetrieveHook="abortingRetrieval";
 try {
  smmAcquisitionRetrieveCapped(1,$item[seal tooth],200);
 } finally {
  if (limitDuring=="200" && smmRecoveryTestProperties["autoBuyPriceLimit"]=="20000" && smmRecoveryTestProperties["buyScript"]=="fixture-buy") print("PASS smmAcquisitionAbortTest: 1 checks");
  else print("FAIL: an abort during a capped retrieval must restore autoBuyPriceLimit and buyScript (limit during: "+limitDuring+", after: "+smmRecoveryTestProperties["autoBuyPriceLimit"]+")");
 }
}
