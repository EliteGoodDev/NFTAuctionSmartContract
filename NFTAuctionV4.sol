// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/Strings.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "./ERC721A.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";

contract NFTAuctionV4 is ERC721A, Ownable, ReentrancyGuard, IERC721Receiver {
    using Strings for uint256; // Use the Strings library for uint256
    uint256 public nextTokenId = 1;

    string public baseURI;
    string public baseExtension = ".json";
    uint256 public constant MIN_AUCTION_DURATION = 1 hours;
    uint256 public constant MAX_AUCTION_DURATION = 7 days;
    mapping(uint256 => string) internal tokenURIs;
    bool public readyToMint = true;
    address public dumpWallet;

    struct Auction {
        uint256 tokenId;
        uint256 startTime;
        uint256 duration;
        uint256 basePrice;
        uint256 highestBid;
        address highestBidder;
        address previousBidder;
        address[] bidders;
        uint256 minimumBidIncrement;
        status status;
    }
    struct Bid {
        address bidder;
        uint256 amount;
    }
    struct AuctionPayload {
        uint256 tokenId;
        uint256 startTime;
        uint256 duration;
        uint256 basePrice;
        uint256 highestBid;
        address highestBidder;
        address previousBidder;
        string tokenURI;
        uint256 minimumBidIncrement;
        status status;
        Bid[] bids;
    }
    struct UpcomingAuctionPayload {
        uint256 tokenId;
        string tokenURI;
    }

    enum status {
        idle,
        live,
        Ended,
        completed,
        cancelled
    }

    mapping(uint256 => Auction) public auctions;
    mapping(uint256 => mapping(address => uint256[])) public bids;

    event AuctionCreated(uint256 tokenId, uint256 duration, uint256 basePrice);
    event ERC721Received(address operator, address from, uint256 tokenId);
    event BidPlaced(uint256 tokenId, address bidder, uint256 amount);
    event AuctionEnded(uint256 tokenId);
    event AuctionCancelled(uint256 tokenId);
    event MinimumBidIncrementUpdated(
        uint256 indexed tokenId,
        uint256 newIncrement
    );

    constructor(
        string memory _initBaseURI,
        string memory tokenName,
        string memory tokenSymbol,
        address _dumpWallet
    ) ERC721A(tokenName, tokenSymbol) Ownable(msg.sender) ReentrancyGuard() {
        baseURI = _initBaseURI;
        dumpWallet = _dumpWallet;
    }

    function createAuction(
        uint256 tokenId,
        uint256 duration,
        uint256 basePrice,
        uint256 _minimumBidIncrement,
        string memory uri
    ) public onlyOwner {
        require(tokenId < nextTokenId, "NFT does not exist");
        require(tokenId <= 11, "Token ID must be less than or equal to 11");
        require(duration > 0, "Duration must be greater than 0");
        require(
            duration >= MIN_AUCTION_DURATION &&
                duration <= MAX_AUCTION_DURATION,
            "Invalid duration"
        );
        require(basePrice > 0, "Base price must be greater than 0");
        require(bytes(uri).length > 0, "Token URI must be greater than 0");
        require(auctions[tokenId].tokenId == 0, "Auction already exists");
        tokenURIs[tokenId] = uri;

        // Approve contract to transfer the NFT
        _approve(msg.sender, tokenId);

        Auction memory newAuction = Auction({
            tokenId: tokenId,
            startTime: 0,
            duration: duration,
            basePrice: basePrice,
            highestBid: 0,
            highestBidder: address(0),
            previousBidder: address(0),
            bidders: new address[](0),
            minimumBidIncrement: _minimumBidIncrement,
            status: status.idle
        });

        auctions[tokenId] = newAuction;
        emit AuctionCreated(tokenId, duration, basePrice);
    }
    function bid(uint256 tokenId) public payable nonReentrant {
        require(tokenId < nextTokenId, "NFT have not been minted yet");
        require(auctions[tokenId].tokenId == tokenId, "Auction not listed yet");

        if (auctions[tokenId].status == status.live) {
            require(
                auctions[tokenId].startTime + auctions[tokenId].duration >
                    block.timestamp,
                "Auction has ended"
            );

            // Save the current highest bidder before updating
            address previousHighestBidder = auctions[tokenId].highestBidder;
            uint256 previousHighestBid = auctions[tokenId].highestBid;

            require(
                msg.value >=
                    previousHighestBid + auctions[tokenId].minimumBidIncrement,
                "invalid ether sent"
            );

            // Update state
            auctions[tokenId].highestBid = msg.value;
            auctions[tokenId].highestBidder = msg.sender;
            auctions[tokenId].previousBidder = previousHighestBidder; // Store the previous highest bidder

            // Refund the previous highest bidder
            if (previousHighestBidder != address(0)) {
                payable(previousHighestBidder).transfer(previousHighestBid);
            }

            // Handle time extension
            uint256 timeLeft = (auctions[tokenId].startTime +
                auctions[tokenId].duration) - block.timestamp;
            if (timeLeft <= 5 minutes) {
                auctions[tokenId].duration += 5 minutes - timeLeft;
            }
        } else if (auctions[tokenId].status == status.idle) {
            require(
                msg.value >= auctions[tokenId].basePrice,
                "invalid ether sent"
            );
            auctions[tokenId].startTime = block.timestamp;
            auctions[tokenId].status = status.live;
            auctions[tokenId].highestBid = msg.value;
            auctions[tokenId].highestBidder = msg.sender;
            auctions[tokenId].previousBidder = address(0); // No previous bidder for first bid
        } else {
            revert("Auction not in valid state for bidding");
        }

        // Record the bid
        bids[tokenId][msg.sender].push(msg.value);

        // Add bidder to the list if not already present
        if (bids[tokenId][msg.sender].length == 1) {
            auctions[tokenId].bidders.push(msg.sender);
        }

        emit BidPlaced(tokenId, msg.sender, msg.value);
    }

    function endAuction(uint256 tokenId) public onlyOwner {
        require(tokenId < nextTokenId, "nft does not exist");
        require(auctions[tokenId].tokenId == tokenId, "auction not listed yet");
        require(
            auctions[tokenId].status == status.live ||
                auctions[tokenId].status == status.idle,
            "Auction is not live"
        );

        auctions[tokenId].status = status.Ended;

        // Transfer NFT to winner using transferFrom since the contract owns the NFT
        transferFrom(address(this), auctions[tokenId].highestBidder, tokenId);

        auctions[tokenId].status = (auctions[tokenId].highestBidder ==
            dumpWallet)
            ? status.cancelled
            : status.completed;

        emit AuctionEnded(tokenId);
    }

    function cancelAuction(uint256 tokenId) public onlyOwner {
        require(tokenId < nextTokenId, "nft does not exist");
        require(auctions[tokenId].tokenId == tokenId, "auction not listed yet");
        require(
            auctions[tokenId].status == status.live ||
                auctions[tokenId].status == status.idle,
            "Auction is not live or already ended"
        );
        if (auctions[tokenId].status == status.live) {
            payable(auctions[tokenId].highestBidder).transfer(
                auctions[tokenId].highestBid
            );
        }
        auctions[tokenId].highestBidder = dumpWallet;
        auctions[tokenId].highestBid = 0;
        auctions[tokenId].status = status.cancelled;
        emit AuctionCancelled(tokenId);
    }

    function checkIfAllAuctionsAreEnded() internal view returns (bool) {
        if (nextTokenId != 12) {
            return false;
        }

        for (uint256 i = 1; i <= 11; i++) {
            if (
                auctions[i].status != status.Ended &&
                auctions[i].status != status.cancelled
            ) {
                return false;
            }
        }
        return true;
    }

    function _setTokenURI(uint256 quantity) internal virtual {
        for (uint256 i = 0; i < quantity; ) {
            tokenURIs[nextTokenId] = "blank";
            nextTokenId++;
            unchecked {
                i++;
            }
        }
    }

    function ownerMint(uint256 quantity) public onlyOwner {
        require(readyToMint, "Not ready to mint,auctions in progress");
        require(nextTokenId + quantity <= 12, "Max supply reached");
        _safeMint(address(this), quantity);
        _setTokenURI(quantity);

        if (nextTokenId == 12) {
            readyToMint = false;
        }
    }

    function _baseURI() internal view virtual override returns (string memory) {
        return baseURI;
    }

    function multiTokenURI(
        uint256[] memory tokenIds
    ) public view returns (string[] memory) {
        string[] memory uris = new string[](tokenIds.length);
        for (uint i = 0; i < tokenIds.length; i++) {
            require(
                _exists(tokenIds[i]),
                "ERC721Metadata: URI query for nonexistent token"
            );

            string memory currentBaseURI = _baseURI();
            uris[i] = bytes(currentBaseURI).length > 0
                ? string(
                    abi.encodePacked(
                        currentBaseURI,
                        tokenURIs[tokenIds[i]],
                        baseExtension
                    )
                )
                : "";
        }
        return uris;
    }

    function tokenURI(
        uint256 tokenId
    ) public view virtual override returns (string memory) {
        require(
            _exists(tokenId),
            "ERC721Metadata: URI query for nonexistent token"
        );

        string memory currentBaseURI = _baseURI();
        return
            bytes(currentBaseURI).length > 0
                ? string(
                    abi.encodePacked(
                        currentBaseURI,
                        tokenURIs[tokenId],
                        baseExtension
                    )
                )
                : "";
    }

    function withdraw() external onlyOwner nonReentrant {
        uint256 balance = address(this).balance;
        (bool success, ) = payable(msg.sender).call{value: balance}("");
        require(success, "Transfer failed");
    }

    function getUpcomingAuctions()
        public
        view
        returns (UpcomingAuctionPayload[] memory)
    {
        uint256 count = 0;
        for (uint256 i = 1; i < nextTokenId; i++) {
            if (auctions[i].tokenId != i) {
                count++;
            }
        }
        UpcomingAuctionPayload[]
            memory upcomingAuctions = new UpcomingAuctionPayload[](count);

        uint256 index = 0;
        for (uint256 i = 1; i < nextTokenId; i++) {
            if (auctions[i].tokenId != i) {
                upcomingAuctions[index] = UpcomingAuctionPayload({
                    tokenId: i,
                    tokenURI: tokenURIs[i]
                });
                index++;
            }
        }

        return upcomingAuctions;
    }

    function getLiveAuctions() public view returns (AuctionPayload[] memory) {
        uint256 count = 0;
        for (uint256 i = 1; i <= nextTokenId; i++) {
            if (
                auctions[i].status == status.live ||
                auctions[i].status == status.idle
            ) {
                count++;
            }
        }

        AuctionPayload[] memory liveAuctions = new AuctionPayload[](count);
        uint256 index = 0;
        for (uint256 i = 1; i <= nextTokenId; i++) {
            if (
                auctions[i].status == status.live ||
                auctions[i].status == status.idle
            ) {
                liveAuctions[index] = AuctionPayload({
                    tokenId: auctions[i].tokenId,
                    startTime: auctions[i].startTime,
                    duration: auctions[i].duration,
                    basePrice: auctions[i].basePrice,
                    highestBid: auctions[i].highestBid,
                    highestBidder: auctions[i].highestBidder,
                    previousBidder: auctions[i].previousBidder,
                    status: auctions[i].status,
                    tokenURI: tokenURIs[auctions[i].tokenId],
                    minimumBidIncrement: auctions[i].minimumBidIncrement,
                    bids: getBids(auctions[i].tokenId)
                });
                index++;
            }
        }

        return liveAuctions;
    }

    function getBids(uint256 tokenId) public view returns (Bid[] memory) {
        require(tokenId <= nextTokenId, "Token ID does not exist");

        // Get auction details
        Auction storage auction = auctions[tokenId];
        address[] memory bidders = auction.bidders;

        // Calculate total number of bids
        uint256 totalBids = 0;
        for (uint256 i = 0; i < bidders.length; i++) {
            totalBids += bids[tokenId][bidders[i]].length;
        }

        // Create array of all bids
        Bid[] memory allBids = new Bid[](totalBids);
        uint256 currentIndex = 0;

        // Populate all bids
        for (uint256 i = 0; i < bidders.length; i++) {
            uint256[] memory bidderBids = bids[tokenId][bidders[i]];
            for (uint256 j = 0; j < bidderBids.length; j++) {
                allBids[currentIndex] = Bid({
                    bidder: bidders[i],
                    amount: bidderBids[j]
                });
                currentIndex++;
            }
        }

        return allBids;
    }
    function getEndedAuctions() public view returns (AuctionPayload[] memory) {
        uint256 count = 0;
        for (uint256 i = 1; i <= nextTokenId; i++) {
            if (
                auctions[i].status == status.Ended ||
                auctions[i].status == status.completed ||
                auctions[i].status == status.cancelled
            ) {
                count++;
            }
        }

        AuctionPayload[] memory endedAuctions = new AuctionPayload[](count);
        uint256 index = 0;
        for (uint256 i = 1; i <= nextTokenId; i++) {
            if (
                auctions[i].status == status.Ended ||
                auctions[i].status == status.completed ||
                auctions[i].status == status.cancelled
            ) {
                endedAuctions[index] = AuctionPayload({
                    tokenId: auctions[i].tokenId,
                    startTime: auctions[i].startTime,
                    duration: auctions[i].duration,
                    basePrice: auctions[i].basePrice,
                    highestBid: auctions[i].highestBid,
                    highestBidder: auctions[i].highestBidder,
                    previousBidder: auctions[i].previousBidder,
                    status: auctions[i].status,
                    tokenURI: tokenURIs[auctions[i].tokenId],
                    minimumBidIncrement: auctions[i].minimumBidIncrement,
                    bids: getBids(auctions[i].tokenId)
                });
                index++;
            }
        }

        return endedAuctions;
    }
    function getAuctionForTokenId(
        uint256 tokenId
    ) public view returns (AuctionPayload memory) {
        require(tokenId <= nextTokenId, "Token ID does not exist");
        require(auctions[tokenId].tokenId == tokenId, "auction not listed yet");
        AuctionPayload memory auction = AuctionPayload({
            tokenId: auctions[tokenId].tokenId,
            startTime: auctions[tokenId].startTime,
            duration: auctions[tokenId].duration,
            basePrice: auctions[tokenId].basePrice,
            highestBid: auctions[tokenId].highestBid,
            highestBidder: auctions[tokenId].highestBidder,
            previousBidder: auctions[tokenId].previousBidder,
            status: auctions[tokenId].status,
            tokenURI: tokenURIs[auctions[tokenId].tokenId],
            minimumBidIncrement: auctions[tokenId].minimumBidIncrement,
            bids: getBids(auctions[tokenId].tokenId)
        });
        return auction;
    }
    function setMinimumBidIncrement(
        uint256 _minimumBidIncrement,
        uint256 tokenId
    ) public onlyOwner {
        require(tokenId < nextTokenId, "Token ID does not exist");
        require(auctions[tokenId].status == status.live, "Auction is not live");

        auctions[tokenId].minimumBidIncrement = _minimumBidIncrement;
        emit MinimumBidIncrementUpdated(tokenId, _minimumBidIncrement);
    }
    function onERC721Received(
        address operator,
        address from,
        uint256 tokenId,
        bytes calldata data
    ) external override returns (bytes4) {
        emit ERC721Received(operator, from, tokenId);
        return this.onERC721Received.selector;
    }

    function getAuctionStatus(
        uint256 tokenId
    )
        public
        view
        returns (bool exists, status auctionStatus, uint256 timeLeft)
    {
        require(tokenId < nextTokenId, "NFT does not exist");
        require(tokenId <= 11, "Token ID must be less than or equal to 11");

        Auction memory auction = auctions[tokenId];
        exists = (auction.tokenId != 0);
        auctionStatus = auction.status;

        if (auction.status == status.live) {
            if (block.timestamp < auction.startTime + auction.duration) {
                timeLeft =
                    auction.startTime +
                    auction.duration -
                    block.timestamp;
            } else {
                timeLeft = 0;
            }
        } else {
            timeLeft = 0;
        }
    }

    function setBaseURI(string memory _newBaseURI) public onlyOwner {
        baseURI = _newBaseURI;
    }

    function setTokenURI(
        uint256 tokenId,
        string memory _tokenURI
    ) public onlyOwner {
        require(_exists(tokenId), "URI set of nonexistent token");
        require(
            bytes(_tokenURI).length > 0,
            "Token URI must be greater than 0"
        );
        tokenURIs[tokenId] = _tokenURI;
    }

    function setBaseExtension(
        string memory _newBaseExtension
    ) public onlyOwner {
        baseExtension = _newBaseExtension;
    }
}
