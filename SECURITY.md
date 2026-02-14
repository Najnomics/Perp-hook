# Security Policy

## 🛡️ Security Overview

PerpHook takes security seriously. This document outlines our security practices, how to report vulnerabilities, and our response process.

## 📊 Security Status

- ✅ **Formal Verification**: Critical math functions verified with Certora
- ✅ **Static Analysis**: All contracts scanned with Slither and MythX  
- ✅ **Fuzzing**: Extensive fuzzing with Foundry and Echidna
- ✅ **Code Review**: Multi-stage review process with security focus
- ⏳ **External Audit**: Professional audit scheduled (post-hackathon)

## 🔒 Supported Versions

We provide security updates for the following versions:

| Version | Supported          |
| ------- | ------------------ |
| 1.0.x   | ✅ Full support    |
| 0.9.x   | ⚠️ Security fixes only |
| < 0.9   | ❌ No longer supported |

## 🚨 Reporting a Vulnerability

### Responsible Disclosure

If you discover a security vulnerability, please follow responsible disclosure:

1. **DO NOT** create a public GitHub issue
2. **DO NOT** discuss the vulnerability publicly
3. **DO** report it privately using one of the methods below

### How to Report

#### Option 1: Email (Preferred)
Send details to: **security@perphook.xyz**

Include:
- Description of the vulnerability
- Steps to reproduce
- Potential impact
- Suggested fix (if any)
- Your contact information

#### Option 2: GitHub Security Advisory
Create a [private security advisory](https://github.com/najnomics/perphook/security/advisories/new) on our GitHub repository.

#### Option 3: Encrypted Communication
For highly sensitive issues, use our PGP key:

```
-----BEGIN PGP PUBLIC KEY BLOCK-----
[PGP Key will be added when project goes live]
-----END PGP PUBLIC KEY BLOCK-----
```

### Response Timeline

We commit to the following response times:

| Severity | Initial Response | Status Update | Fix Timeline |
|----------|------------------|---------------|--------------|
| Critical | 24 hours | Daily | 2-7 days |
| High     | 48 hours | Weekly | 1-2 weeks |
| Medium   | 5 days | Bi-weekly | 2-4 weeks |
| Low      | 2 weeks | Monthly | 1-3 months |

### Severity Classification

#### Critical
- Immediate threat to user funds
- Protocol-level exploits
- Complete system compromise
- Remote code execution

Examples:
- Drain all positions exploit
- Oracle manipulation with economic impact >$100k
- Access control bypass allowing admin functions

#### High  
- Significant economic impact
- User fund theft (limited scope)
- Protocol functionality disruption

Examples:
- Individual position theft
- Liquidation mechanism bypass
- Funding rate manipulation

#### Medium
- Limited economic impact
- Denial of service attacks
- Information disclosure

Examples:
- Gas griefing attacks
- Position information leakage
- Temporary service disruption

#### Low
- Minor economic impact
- Edge case vulnerabilities
- Informational issues

Examples:
- Rounding errors causing dust
- Misleading error messages
- Cosmetic frontend issues

## 🏆 Bug Bounty Program

### Scope

**In Scope:**
- Smart contracts in `/src` directory
- Frontend application security
- Infrastructure and deployment scripts
- Documentation security implications

**Out of Scope:**
- Third-party dependencies (unless integration specific)
- Social engineering attacks
- Physical attacks
- Denial of service against infrastructure

### Rewards

| Severity | Reward Range | Maximum |
|----------|-------------|---------|
| Critical | $10,000 - $50,000 | $50,000 |
| High     | $2,500 - $10,000 | $10,000 |
| Medium   | $500 - $2,500 | $2,500 |
| Low      | $100 - $500 | $500 |

### Bonus Multipliers

- **First reporter**: +25% bonus
- **Detailed PoC**: +15% bonus  
- **Fix suggestion**: +10% bonus
- **Multiple vulnerabilities**: +20% bonus

### Disqualifications

Reports will be disqualified if:
- Already known and being worked on
- Theoretical without practical impact
- Spam or automated tool output without analysis
- Violates responsible disclosure
- Social engineering or phishing

## 🔍 Security Measures

### Smart Contract Security

#### 1. Access Controls
```solidity
// Role-based access with OpenZeppelin
contract PerpHook is AccessControl {
    bytes32 public constant LIQUIDATOR_ROLE = keccak256("LIQUIDATOR_ROLE");
    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    
    modifier onlyLiquidator() {
        require(hasRole(LIQUIDATOR_ROLE, msg.sender), "Not authorized");
        _;
    }
}
```

#### 2. Reentrancy Protection
```solidity
// Using OpenZeppelin's ReentrancyGuard
function openPosition(...) external nonReentrant {
    // Position opening logic
}
```

#### 3. Input Validation
```solidity
function openPosition(
    PoolKey calldata key,
    bool isLong,
    uint256 collateral,
    uint256 leverage,
    address collateralToken
) external {
    require(collateral > 0, "Zero collateral");
    require(leverage >= 1 && leverage <= 50, "Invalid leverage");
    require(collateralToken != address(0), "Invalid token");
    // ... rest of function
}
```

#### 4. Oracle Security
```solidity
contract OracleAggregator {
    uint256 constant MAX_PRICE_DEVIATION = 200; // 2%
    uint256 constant MAX_PRICE_AGE = 300; // 5 minutes
    
    function getPrice(PoolKey calldata key) external view returns (uint256) {
        // Multi-oracle validation
        // Freshness checks
        // Circuit breakers
    }
}
```

#### 5. Emergency Controls
```solidity
contract PerpHook is Pausable {
    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }
    
    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }
}
```

### Frontend Security

#### 1. Input Sanitization
```typescript
// Validate and sanitize all user inputs
const validateCollateral = (input: string): number => {
  const value = parseFloat(input);
  if (isNaN(value) || value <= 0 || value > MAX_COLLATERAL) {
    throw new Error('Invalid collateral amount');
  }
  return value;
};
```

#### 2. Transaction Verification
```typescript
// Verify transaction parameters before signing
const verifyTransaction = (tx: TransactionRequest): boolean => {
  // Check recipient address
  // Validate amount and gas
  // Confirm user intent
  return isValid;
};
```

#### 3. Secure Storage
```typescript
// Never store private keys in frontend
// Use secure wallet connections
// Encrypt sensitive local data
const encryptedData = CryptoJS.AES.encrypt(data, userPassword);
```

### Infrastructure Security

#### 1. Environment Variables
```bash
# Never commit secrets to git
# Use environment-specific configs
# Rotate keys regularly
PRIVATE_KEY=0x... # From secure storage
RPC_URL=https://... # From env vars
```

#### 2. CI/CD Security
```yaml
# GitHub Actions security
name: Security Checks
on: [push, pull_request]

jobs:
  security:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      - name: Run Slither
        run: slither .
      - name: Run MythX
        run: mythx analyze
```

## 🔐 Cryptographic Security

### Signature Verification
```solidity
// EIP-712 structured data signing
bytes32 constant DOMAIN_SEPARATOR = keccak256(
    abi.encode(
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
        keccak256("PerpHook"),
        keccak256("1"),
        block.chainid,
        address(this)
    )
);
```

### Random Number Generation
```solidity
// Secure randomness for liquidation ordering
function getSecureRandom() internal view returns (uint256) {
    return uint256(keccak256(abi.encodePacked(
        block.timestamp,
        block.prevrandao,
        msg.sender,
        block.number
    )));
}
```

## 🛠️ Security Tools

### Static Analysis
- **Slither**: Automated vulnerability detection
- **MythX**: Comprehensive security analysis
- **Semgrep**: Custom security rules

### Dynamic Analysis  
- **Foundry Fuzzing**: Property-based testing
- **Echidna**: Smart contract fuzzer
- **Manticore**: Symbolic execution

### Formal Verification
- **Certora**: Critical function verification
- **K Framework**: Specification and verification

## 📋 Security Checklist

Before each release, we verify:

### Smart Contracts
- [ ] All functions have proper access controls
- [ ] Input validation on all external functions
- [ ] Reentrancy protection where needed
- [ ] Integer overflow/underflow protection
- [ ] Oracle price validation and circuit breakers
- [ ] Emergency pause mechanisms
- [ ] Gas limit considerations
- [ ] External call safety

### Frontend
- [ ] Input sanitization and validation
- [ ] Secure API communications (HTTPS)
- [ ] No hardcoded secrets or keys
- [ ] Proper error handling
- [ ] XSS protection
- [ ] CSRF protection
- [ ] Content Security Policy headers

### Infrastructure
- [ ] Secure key management
- [ ] Environment variable protection
- [ ] CI/CD pipeline security
- [ ] Dependency vulnerability scanning
- [ ] Access logging and monitoring

## 🚨 Incident Response Plan

### Detection
1. **Automated Monitoring**: Alert systems for unusual activity
2. **Community Reports**: User and developer reports
3. **Third-party Notifications**: Security firm alerts

### Response Team
- **Lead**: Security team leader
- **Technical**: Smart contract developers  
- **Communications**: Community manager
- **Legal**: Legal counsel (if needed)

### Response Process
1. **Immediate Assessment** (0-1 hours)
   - Confirm vulnerability exists
   - Assess severity and impact
   - Activate response team

2. **Containment** (1-6 hours)
   - Pause affected functionality if critical
   - Prevent further exploitation
   - Gather evidence

3. **Investigation** (6-24 hours)
   - Root cause analysis
   - Impact assessment
   - Develop fix strategy

4. **Remediation** (24-72 hours)
   - Implement fix
   - Test thoroughly
   - Coordinate deployment

5. **Communication** (Throughout process)
   - Internal team updates
   - Public disclosure timeline
   - User notifications

6. **Recovery** (72+ hours)
   - Resume normal operations
   - Monitor for issues
   - Conduct post-mortem

### Communication Plan

#### Internal
- Immediate Slack/Discord notifications
- Regular status updates
- Decision documentation

#### External
- Security advisory publication
- Social media updates
- Direct user notifications
- Press releases (if significant)

## 📈 Security Metrics

We track the following security metrics:

### Vulnerability Metrics
- Time to detection
- Time to resolution
- False positive rate
- Vulnerability severity distribution

### Code Quality Metrics
- Test coverage percentage
- Static analysis warnings
- Code review completion rate
- Security review turnaround time

### Incident Metrics
- Mean time to detection (MTTD)
- Mean time to resolution (MTTR)
- Incident severity levels
- User impact duration

## 🤝 Security Community

### Security Advisory Board
We work with security experts:
- Trail of Bits
- Consensys Diligence
- OpenZeppelin
- Independent security researchers

### Community Security Program
- Regular security office hours
- Community vulnerability reports
- Educational security content
- Security-focused hackathons

## 📚 Security Resources

### Internal Resources
- [Security Architecture Document](docs/SECURITY_ARCHITECTURE.md)
- [Threat Model Analysis](docs/THREAT_MODEL.md)
- [Security Testing Guide](docs/SECURITY_TESTING.md)

### External Resources
- [Smart Contract Security Best Practices](https://consensys.github.io/smart-contract-best-practices/)
- [Solidity Security Considerations](https://docs.soliditylang.org/en/latest/security-considerations.html)
- [DeFi Security Best Practices](https://github.com/crytic/building-secure-contracts)

### Training Materials
- OWASP Top 10 for Smart Contracts
- Secure coding practices
- Incident response procedures

## 📞 Contact Information

### Security Team
- **Primary Contact**: security@perphook.xyz
- **Emergency Contact**: +1-XXX-XXX-XXXX
- **PGP Key**: [Public key fingerprint]

### External Partners
- **Audit Firm**: Trail of Bits
- **Bug Bounty Platform**: Immunefi
- **Insurance Provider**: Nexus Mutual

---

## 🏅 Security Hall of Fame

We recognize security researchers who help make PerpHook safer:

### 2025 Contributors
- *[To be updated as reports are received]*

### Recognition Criteria
- Responsible disclosure followed
- Valid vulnerability reported
- Significant contribution to security

---

**Last Updated**: February 2025  
**Next Review**: April 2025

For questions about this security policy, contact: security@perphook.xyz