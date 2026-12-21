"""Reference vectors for the CCTP deposit (HyperCore CCTPDeposit), and a simulation against the live contracts.
Needs: pip install eth-account eth-abi. Prints the JSON to put into HyperCore/Tests/HyperCoreTests/vectors.json."""
import json,os,sys,urllib.request,time
from eth_account import Account
from eth_account.messages import encode_typed_data
from eth_abi import encode
from eth_utils import keccak
def rpc(m,p):
    r=urllib.request.Request("https://arb1.arbitrum.io/rpc",json.dumps({"jsonrpc":"2.0","id":1,"method":m,"params":p}).encode(),{"Content-Type":"application/json","User-Agent":"curl/8"})
    return json.load(urllib.request.urlopen(r,timeout=25))
USDC="0xaf88d065e77c8cC2239327C5EDb3A432268e5831"; EXT="0xA95d9c1F655341597C94393fDdc30cf3c08E4fcE"; FWD="0xb21D281DEdb17AE5B501F6AA8256fe38C4e45757"
MESSENGER="0x28b5a0e9C621a5BadaA536219b3a228C8168cf5d"
v=json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)),"../HyperCore/Tests/HyperCoreTests/vectors.json"))); acct=Account.from_key(v["privateKey"])
types={"ReceiveWithAuthorization":[{"name":n,"type":t} for n,t in [("from","address"),("to","address"),("value","uint256"),("validAfter","uint256"),("validBefore","uint256"),("nonce","bytes32")]]}
def build(value,after,before,nonce,frm=acct):
    msg={"from":frm.address,"to":EXT,"value":value,"validAfter":after,"validBefore":before,"nonce":nonce}
    sm=encode_typed_data({"name":"USD Coin","version":"2","chainId":42161,"verifyingContract":USDC},types,msg)
    s=frm.sign_message(sm)
    hook=b"cctp-forward".ljust(24,b"\0")+(0).to_bytes(4,"big")+(24).to_bytes(4,"big")+bytes.fromhex(frm.address[2:])+(0).to_bytes(4,"big")
    b32=lambda a: bytes(12)+bytes.fromhex(a[2:])
    sel=keccak(text="batchDepositForBurnWithAuth((uint256,uint256,uint256,bytes32,uint8,bytes32,bytes32),(uint256,uint32,bytes32,bytes32,uint256,uint32,bytes))")[:4]
    body=encode(["(uint256,uint256,uint256,bytes32,uint8,bytes32,bytes32)","(uint256,uint32,bytes32,bytes32,uint256,uint32,bytes)"],
      [(value,after,before,nonce,s.v,s.r.to_bytes(32,"big"),s.s.to_bytes(32,"big")),(value,19,b32(FWD),b32(FWD),200000,1000,hook)])
    dig=keccak(b"\x19"+sm.version+sm.header+sm.body)
    return "0x"+(sel+body).hex(),s.signature.hex(),dig.hex(),hook.hex()

def burn_direct(value, frm):
    """approve + depositForBurnWithHook: used for smart accounts (EIP-7702), which cannot sign the authorization."""
    hook=b"cctp-forward".ljust(24,b"\0")+(0).to_bytes(4,"big")+(24).to_bytes(4,"big")+bytes.fromhex(frm.address[2:])+(0).to_bytes(4,"big")
    b32=lambda a: bytes(12)+bytes.fromhex(a[2:])
    approve=keccak(text="approve(address,uint256)")[:4]+encode(["address","uint256"],[MESSENGER,value])
    burn=keccak(text="depositForBurnWithHook(uint256,uint32,bytes32,address,bytes32,uint256,uint32,bytes)")[:4]+encode(
        ["uint256","uint32","bytes32","address","bytes32","uint256","uint32","bytes"],
        [value,19,b32(FWD),USDC,b32(FWD),200000,1000,hook])
    return "0x"+approve.hex(),"0x"+burn.hex()

if __name__=="__main__":
    nonce=bytes(range(32))
    data,sig,dig,hook=build(12_500_000,1766000000,1766003600,nonce)
    approve,burn=burn_direct(12_500_000,acct)
    x=lambda s:"0x"+s.removeprefix("0x")
    print(json.dumps({"cctpDeposit":{"value":12500000,"validAfter":1766000000,"validBefore":1766003600,"nonce":x(nonce.hex()),
        "digest":x(dig),"signature":x(sig),"calldata":data,"hookData":x(hook),"approve":approve,"burn":burn}},indent=1))
    # Live simulation with a throw-away account that is given 100 USDC only inside the simulation.
    now=int(time.time()); frm=Account.create()
    bal=keccak(encode(["address","uint256"],[frm.address,9]))
    allow=keccak(encode(["address","bytes32"],[MESSENGER,keccak(encode(["address","uint256"],[frm.address,10]))]))
    amt="0x"+(100_000_000).to_bytes(32,"big").hex(); ov={USDC:{"stateDiff":{"0x"+bal.hex().removeprefix("0x"):amt,"0x"+allow.hex().removeprefix("0x"):amt}}}
    d,*_=build(12_500_000,now-60,now+3600,os.urandom(32),frm); a,b=burn_direct(12_500_000,frm)
    for name,to,c in [("authorized",EXT,d),("approve",USDC,a),("direct burn",MESSENGER,b)]:
        r=rpc("eth_call",[{"from":frm.address,"to":to,"data":c},"latest",ov]); print(name,r.get("result",r.get("error")),file=sys.stderr)
