# Contributing to PerpHook

We welcome contributions to PerpHook! This document will help you get started.

## 📋 Table of Contents

- [Getting Started](#getting-started)
- [Development Setup](#development-setup)
- [Making Changes](#making-changes)
- [Coding Standards](#coding-standards)
- [Testing](#testing)
- [Submitting Changes](#submitting-changes)
- [Review Process](#review-process)
- [Community Guidelines](#community-guidelines)

## 🚀 Getting Started

### Prerequisites

Before you start contributing, make sure you have:

- Node.js 18+
- Foundry latest version
- Git
- A GitHub account
- Basic understanding of Solidity, React, and TypeScript

### Areas for Contribution

We welcome contributions in these areas:

1. **Smart Contracts**
   - Bug fixes and improvements
   - Gas optimization
   - Security enhancements
   - New feature implementations

2. **Frontend Development**
   - UI/UX improvements
   - New components and features
   - Performance optimizations
   - Mobile responsiveness

3. **Documentation**
   - Technical documentation
   - User guides and tutorials
   - API documentation
   - Code comments

4. **Testing**
   - Unit tests
   - Integration tests
   - Fuzzing tests
   - Frontend tests

5. **Infrastructure**
   - Deployment scripts
   - CI/CD improvements
   - Monitoring and analytics
   - Performance optimizations

## 💻 Development Setup

### 1. Fork and Clone

```bash
# Fork the repository on GitHub, then clone your fork
git clone https://github.com/YOUR_USERNAME/perphook.git
cd perphook
```

### 2. Set Up Smart Contracts

```bash
cd contracts
forge install
forge build
forge test
```

### 3. Set Up Frontend

```bash
cd frontend
npm install
cp .env.example .env.local
# Edit .env.local with your configuration
npm run dev
```

### 4. Set Up Development Environment

```bash
# Install pre-commit hooks
npm install -g husky
husky install

# Set up git hooks
echo "forge fmt && forge test" > .git/hooks/pre-commit
chmod +x .git/hooks/pre-commit
```

## 🔨 Making Changes

### Development Workflow

1. **Create a Branch**
   ```bash
   git checkout -b feature/your-feature-name
   # or
   git checkout -b fix/issue-description
   ```

2. **Make Your Changes**
   - Keep changes focused and atomic
   - Write clean, readable code
   - Follow existing patterns and conventions
   - Add appropriate tests

3. **Test Your Changes**
   ```bash
   # Test smart contracts
   forge test
   
   # Test frontend
   cd frontend
   npm test
   
   # Run linting
   forge fmt --check
   npm run lint
   ```

4. **Commit Your Changes**
   ```bash
   git add .
   git commit -m "type(scope): description
   
   - Detailed explanation of changes
   - Reference any issues: Fixes #123"
   ```

### Commit Message Format

We use [Conventional Commits](https://conventionalcommits.org/):

```
type(scope): description

Body explaining what and why vs. how
```

**Types:**
- `feat`: New feature
- `fix`: Bug fix
- `docs`: Documentation changes
- `style`: Formatting, missing semicolons, etc.
- `refactor`: Code restructuring without changing functionality
- `test`: Adding or updating tests
- `chore`: Maintenance tasks

**Examples:**
```bash
feat(contracts): add liquidation batching functionality

- Implement batch liquidation to reduce gas costs
- Add tests for batch operations
- Update documentation

fix(frontend): resolve position PnL calculation bug

- Fix negative PnL display issue
- Add proper number formatting
- Fixes #456

docs(readme): update deployment instructions

- Add Unichain testnet setup steps
- Include environment variable examples
- Update contract addresses
```

## 📝 Coding Standards

### Smart Contracts

1. **Solidity Style Guide**
   ```solidity
   // Use NatSpec comments
   /// @notice Transfer tokens from caller to recipient
   /// @param to Recipient address
   /// @param amount Amount to transfer
   /// @return success Transfer success status
   function transfer(address to, uint256 amount) external returns (bool success);
   
   // Use descriptive variable names
   uint256 liquidationThreshold = 500; // 5%
   
   // Group related functionality
   // ===== POSITION MANAGEMENT =====
   
   // Use events for important state changes
   emit PositionOpened(positionId, trader, size, leverage);
   ```

2. **Security Best Practices**
   - Use `nonReentrant` modifier for external calls
   - Validate all inputs
   - Use SafeMath or Solidity 0.8+ overflow protection
   - Follow checks-effects-interactions pattern
   - Add access controls where needed

3. **Gas Optimization**
   - Use `uint256` instead of smaller integers when possible
   - Pack structs efficiently
   - Use `memory` vs `storage` appropriately
   - Batch operations when possible

### Frontend

1. **React/TypeScript Best Practices**
   ```typescript
   // Use proper TypeScript typing
   interface PositionProps {
     position: Position;
     onClose: (id: string) => void;
   }
   
   // Use descriptive component names
   export function PositionCard({ position, onClose }: PositionProps) {
     // Component logic
   }
   
   // Use hooks effectively
   const { positions, isLoading, error } = usePositions();
   ```

2. **Code Organization**
   - Keep components small and focused
   - Use custom hooks for business logic
   - Separate API logic into services
   - Use proper file and folder structure

3. **Styling**
   - Use Tailwind CSS classes
   - Follow mobile-first responsive design
   - Maintain consistent spacing and colors
   - Use semantic HTML elements

## 🧪 Testing

### Smart Contract Tests

1. **Unit Tests**
   ```solidity
   function testOpenPosition() public {
       uint256 positionId = perpHook.openPosition(
           poolKey,
           true, // isLong
           1000e6, // collateral
           10, // leverage
           address(collateralToken)
       );
       
       assertEq(positionId, 1);
       
       Position memory position = perpHook.getPosition(positionId);
       assertEq(position.collateral, 1000e6);
       assertEq(position.leverage, 10);
   }
   ```

2. **Integration Tests**
   ```solidity
   function testCompletePositionLifecycle() public {
       // Open position
       uint256 positionId = openTestPosition();
       
       // Price moves
       mockOracle.setPrice(2500e8);
       
       // Close position
       perpHook.closePosition(positionId);
       
       // Verify final state
       Position memory position = perpHook.getPosition(positionId);
       assertEq(position.size, 0);
   }
   ```

3. **Fuzzing Tests**
   ```solidity
   function testFuzzOpenPosition(
       uint256 collateral,
       uint256 leverage,
       bool isLong
   ) public {
       collateral = bound(collateral, 0.1 ether, 1000 ether);
       leverage = bound(leverage, 1, 50);
       
       // Test should not revert with valid inputs
       perpHook.openPosition(poolKey, isLong, collateral, leverage, address(collateralToken));
   }
   ```

### Frontend Tests

```typescript
describe('OrderForm', () => {
  it('calculates position size correctly', () => {
    render(<OrderForm />);
    
    fireEvent.change(screen.getByLabelText('Collateral'), {
      target: { value: '1000' }
    });
    fireEvent.change(screen.getByLabelText('Leverage'), {
      target: { value: '10' }
    });
    
    expect(screen.getByText('$10,000')).toBeInTheDocument();
  });
});
```

### Test Coverage

Maintain high test coverage:
- Smart contracts: >90%
- Frontend components: >80%
- Critical paths: 100%

## 📤 Submitting Changes

### Pull Request Process

1. **Update Documentation**
   - Update README if adding new features
   - Add/update API documentation
   - Update CHANGELOG.md

2. **Create Pull Request**
   ```bash
   git push origin feature/your-feature-name
   ```
   Then create a PR on GitHub with:
   - Clear, descriptive title
   - Detailed description of changes
   - Screenshots for UI changes
   - Testing instructions
   - Related issue references

3. **PR Template**
   ```markdown
   ## Description
   Brief description of changes
   
   ## Type of Change
   - [ ] Bug fix
   - [ ] New feature
   - [ ] Breaking change
   - [ ] Documentation update
   
   ## Testing
   - [ ] Tests pass locally
   - [ ] New tests added for new functionality
   - [ ] Manual testing completed
   
   ## Screenshots (if applicable)
   
   ## Checklist
   - [ ] Code follows style guidelines
   - [ ] Self-review completed
   - [ ] Documentation updated
   - [ ] No new warnings introduced
   ```

### Review Criteria

Pull requests will be reviewed for:

1. **Functionality**
   - Code works as intended
   - Edge cases handled
   - No breaking changes (unless intentional)

2. **Code Quality**
   - Clean, readable code
   - Follows established patterns
   - Proper error handling

3. **Testing**
   - Adequate test coverage
   - Tests actually test the functionality
   - Tests pass consistently

4. **Documentation**
   - Code is well-commented
   - Documentation updated
   - Clear commit messages

## 👁️ Review Process

### Review Timeline

- Initial review: Within 2-3 days
- Follow-up reviews: Within 1-2 days
- Final approval: 1-2 maintainer approvals required

### Review Stages

1. **Automated Checks**
   - Tests must pass
   - Linting must pass
   - Build must succeed

2. **Code Review**
   - Functionality review
   - Security considerations
   - Performance implications
   - Code quality assessment

3. **Final Approval**
   - Maintainer approval
   - Documentation review
   - Integration testing

### Addressing Feedback

- Respond to all review comments
- Make requested changes promptly
- Ask for clarification if needed
- Re-request review after changes

## 🤝 Community Guidelines

### Be Respectful

- Use welcoming and inclusive language
- Respect differing viewpoints and experiences
- Give and gracefully accept constructive feedback
- Focus on what's best for the community

### Be Collaborative

- Help others learn and grow
- Share knowledge and best practices
- Be patient with new contributors
- Celebrate others' contributions

### Communication Channels

- **GitHub Issues**: Bug reports, feature requests
- **GitHub Discussions**: General discussion, questions
- **Discord**: Real-time chat, community support
- **Twitter**: Updates and announcements

### Getting Help

If you need help:

1. Check existing documentation
2. Search GitHub issues
3. Ask in Discord #dev-help channel
4. Create a GitHub discussion
5. Reach out to maintainers

### Recognition

Contributors will be recognized:

- In project README
- In release notes
- Special Discord roles
- Annual contributor highlights

## 🏷️ Issue Labels

We use labels to organize issues:

- `good-first-issue`: Perfect for newcomers
- `help-wanted`: Community contributions welcome
- `bug`: Something isn't working
- `enhancement`: New feature or improvement
- `documentation`: Documentation improvements needed
- `security`: Security-related issues
- `performance`: Performance improvements
- `frontend`: Frontend-related issues
- `contracts`: Smart contract issues

## 📋 Release Process

### Version Numbering

We follow [Semantic Versioning](https://semver.org/):
- `MAJOR.MINOR.PATCH`
- Breaking changes increment MAJOR
- New features increment MINOR  
- Bug fixes increment PATCH

### Release Checklist

1. Update version numbers
2. Update CHANGELOG.md
3. Tag release in git
4. Deploy to testnet
5. Deploy to mainnet (if applicable)
6. Update documentation
7. Announce release

## 📈 Tracking Contributions

### Contribution Types

We track different types of contributions:

1. **Code Contributions**
   - Smart contract improvements
   - Frontend features
   - Bug fixes
   - Performance optimizations

2. **Documentation Contributions**
   - Technical documentation
   - User guides
   - Code comments
   - Translation work

3. **Community Contributions**
   - Issue triage
   - Code review
   - Community support
   - Content creation

### Contributor Recognition

Top contributors receive:
- Maintainer status
- Special badges
- Conference speaking opportunities
- Early access to new features

## 📞 Contact

### Maintainers

- **Najnomics** (Lead Developer)
  - GitHub: [@najnomics](https://github.com/najnomics)
  - Discord: najnomics#1234
  - Email: najnomics@perphook.xyz

### Community

- **Discord**: [Join our Discord](https://discord.gg/perphook)
- **Twitter**: [@PerpHook](https://twitter.com/perphook)
- **Email**: hello@perphook.xyz

---

Thank you for contributing to PerpHook! Your contributions make this project better for everyone. 🚀